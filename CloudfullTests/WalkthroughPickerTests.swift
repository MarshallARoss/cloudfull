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

    // MARK: resolveLocal (early-stop local check)

    private static func pool(_ n: Int) -> [C] {
        (0..<n).map { C(id: "v\($0)", isLocal: false, created: date($0)) }   // v(n-1) is the newest
    }

    @Test("resolveLocal stops after 3 local videos (2 plus one spare)")
    func resolveStopsAfterTwoLocals() {
        var calls: [String] = []
        var rng = SplitMix64(seed: 3)
        let r = WalkthroughPicker.resolveLocal(Self.pool(20), using: &rng) { id in calls.append(id); return true }
        #expect(calls.count == 3)
        #expect(r.checked == 3)
        #expect(r.candidates.filter(\.isLocal).count == 3)
        #expect(r.candidates.count == 20)
    }

    @Test("resolveLocal checks every other candidate when fewer than 3 are local and the pool is small")
    func resolveChecksAllWhenFewLocals() {
        var calls = 0
        var rng = SplitMix64(seed: 4)
        let r = WalkthroughPicker.resolveLocal(Self.pool(8), using: &rng) { id in calls += 1; return id == "v3" }
        #expect(calls == 7, "all but the featured one")
        #expect(r.checked == 7)
        #expect(r.candidates.filter(\.isLocal).map(\.id) == ["v3"])
    }

    @Test("resolveLocal makes at most 8 checks when nothing is local (27 remote candidates)")
    func resolveCapsChecks() {
        var calls = 0
        var rng = SplitMix64(seed: 8)
        let r = WalkthroughPicker.resolveLocal(Self.pool(27), using: &rng) { _ in calls += 1; return false }
        #expect(calls == 8)
        #expect(r.checked == 8)
        #expect(r.candidates.count == 27)
        #expect(r.candidates.allSatisfy { !$0.isLocal })
    }

    @Test("resolveLocal never checks the featured candidate")
    func resolveSkipsFeatured() {
        for seed in 1...20 {
            var calls: [String] = []
            var rng = SplitMix64(seed: UInt64(seed))
            _ = WalkthroughPicker.resolveLocal(Self.pool(8), using: &rng) { id in calls.append(id); return false }
            #expect(!calls.contains("v7"), "v7 is the newest, so it is the featured one")
            #expect(calls.count == 7)
        }
        // A favorite is the featured one.
        var withFavorite = Self.pool(6)
        withFavorite[1].isFavorite = true
        var calls: [String] = []
        var rng = SplitMix64(seed: 5)
        _ = WalkthroughPicker.resolveLocal(withFavorite, using: &rng) { id in calls.append(id); return false }
        #expect(!calls.contains("v1"))
    }

    @Test("resolveLocal on empty input checks nothing")
    func resolveEmpty() {
        var rng = SplitMix64(seed: 6)
        let r = WalkthroughPicker.resolveLocal([], using: &rng) { _ in Issue.record("no check expected"); return true }
        #expect(r.candidates.isEmpty)
        #expect(r.checked == 0)
    }

    @Test("resolveLocal feeds choose: videos 1 and 2 are local ones")
    func resolveThenChoose() {
        var rng = SplitMix64(seed: 7)
        let r = WalkthroughPicker.resolveLocal(Self.pool(30), using: &rng) { _ in true }
        let locals = Set(r.candidates.filter(\.isLocal).map(\.id))
        let chosen = WalkthroughPicker.choose(r.candidates, using: &rng)
        #expect(locals.count == 3)
        #expect(Set(chosen.prefix(2)).isSubset(of: locals))
        #expect(chosen[2] == "v29")
    }

    @Test("Prefers local videos for videos 1 and 2")
    func prefersLocal() {
        let c = [C(id: "r1", isLocal: false), C(id: "l1", isLocal: true), C(id: "r2", isLocal: false),
                 C(id: "l2", isLocal: true), C(id: "l3", isLocal: true), C(id: "l4", isLocal: true)]
        var rng = SplitMix64(seed: 1)
        let chosen = WalkthroughPicker.choose(c, using: &rng)
        #expect(chosen.count == 3)
        #expect(chosen.prefix(2).allSatisfy { $0.hasPrefix("l") })
    }

    private static func date(_ day: Int) -> Date { Date(timeIntervalSince1970: Double(day) * 86_400) }

    @Test("Video 3 is a favorite video (the newest favorite), wherever it sits")
    func thirdIsFavorite() {
        let c = [C(id: "a", isLocal: true, created: Self.date(9)),
                 C(id: "fav-old", isLocal: false, isFavorite: true, created: Self.date(2)),
                 C(id: "b", isLocal: true, created: Self.date(8)),
                 C(id: "fav-new", isLocal: false, isFavorite: true, created: Self.date(5)),
                 C(id: "c", isLocal: true, created: Self.date(7))]
        for seed in 1...20 {
            var rng = SplitMix64(seed: UInt64(seed))
            let chosen = WalkthroughPicker.choose(c, count: c.count, using: &rng)
            #expect(chosen[2] == "fav-new")
            #expect(Set(chosen).count == c.count)
            #expect(Set(chosen.prefix(2)).isSubset(of: ["a", "b", "c"]))
        }
    }

    @Test("No favorite video: video 3 is the newest video")
    func thirdIsNewest() {
        let c = [C(id: "a", isLocal: true, created: Self.date(3)),
                 C(id: "new", isLocal: false, created: Self.date(30)),
                 C(id: "b", isLocal: true, created: Self.date(4)),
                 C(id: "c", isLocal: true, created: nil)]
        var rng = SplitMix64(seed: 5)
        let chosen = WalkthroughPicker.choose(c, using: &rng)
        #expect(chosen.count == 3)
        #expect(chosen[2] == "new")
        #expect(WalkthroughPicker.featured(c)?.id == "new")
        #expect(WalkthroughPicker.featured([]) == nil)
    }

    @Test("A favorite with no date still wins over a newer video that is not a favorite")
    func favoriteBeatsNewer() {
        let c = [C(id: "newer", isLocal: true, created: Self.date(50)),
                 C(id: "fav", isLocal: true, isFavorite: true, created: nil)]
        #expect(WalkthroughPicker.featured(c)?.id == "fav")
    }

    @Test("Fills with non-local videos")
    func fillsRemote() {
        let c = [C(id: "l1", isLocal: true), C(id: "r1", isLocal: false), C(id: "r2", isLocal: false), C(id: "r3", isLocal: false)]
        var rng = SplitMix64(seed: 2)
        let chosen = WalkthroughPicker.choose(c, using: &rng)
        #expect(chosen.count == 3)
        #expect(chosen.contains("l1"))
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
