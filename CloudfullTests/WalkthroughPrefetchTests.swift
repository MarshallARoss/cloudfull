//
//  WalkthroughPrefetchTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The early candidate read (`WalkthroughCandidatesPrefetch`) and the wait
/// spinner rule of the walk-through card.
@MainActor
@Suite("WalkthroughPrefetchTests", .serialized)
struct WalkthroughPrefetchTests {

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        var value: Int { lock.lock(); defer { lock.unlock() }; return n }
        func hit() { lock.lock(); n += 1; lock.unlock() }
    }

    private func prefetch(_ counter: Counter, ids: [String] = ["a", "b", "c"], delay: Duration = .zero) -> WalkthroughCandidatesPrefetch {
        WalkthroughCandidatesPrefetch(fetch: {
            counter.hit()
            if delay > .zero { try? await Task.sleep(for: delay) }
            return ids.map { WalkthroughPicker.Candidate(id: $0, isLocal: false) }
        })
    }

    @Test("start() reads once; the walk-through takes that same read and does not start its own")
    func startOnceTakeSame() async {
        let counter = Counter()
        let p = prefetch(counter, delay: .milliseconds(80))
        p.start()
        p.start()
        #expect(p.runs == 1, "a second start while one waits does nothing")
        let got = await p.take()
        #expect(got.map(\.id) == ["a", "b", "c"])
        #expect(counter.value == 1, "take awaited the started read: no second read")
        #expect(!p.isStarted, "taken: forgotten")
    }

    @Test("restart() drops an earlier (empty) read and starts a new one; take() gets the new answer")
    func restartReplacesTheRead() async {
        final class Calls: @unchecked Sendable {
            private let lock = NSLock(); private var n = 0
            func next() -> Int { lock.lock(); defer { lock.unlock() }; n += 1; return n }
        }
        let calls = Calls()
        let p = WalkthroughCandidatesPrefetch(fetch: {
            calls.next() == 1 ? [] : ["a", "b", "c"].map { WalkthroughPicker.Candidate(id: $0, isLocal: false) }
        })
        p.start()
        #expect(p.runs == 1)
        p.restart()
        #expect(p.runs == 2, "restart starts a new read even though one was waiting")
        #expect(await p.take().map(\.id) == ["a", "b", "c"])
    }

    @Test("take() with nothing started reads once by itself; the next take reads again")
    func takeWithoutStart() async {
        let counter = Counter()
        let p = prefetch(counter)
        _ = await p.take()
        #expect(counter.value == 1)
        _ = await p.take()
        #expect(counter.value == 2, "a replay reads again")
    }

    @Test("The 120 s rule: a read 119 s old is reused, a read 120 s old starts a new one")
    func maxAgeRule() async {
        final class Clock: @unchecked Sendable {
            var now = ContinuousClock.now
        }
        let clock = Clock()
        let counter = Counter()
        let p = WalkthroughCandidatesPrefetch(
            fetch: { counter.hit(); return [] },
            now: { clock.now })
        p.start()
        #expect(p.runs == 1)
        clock.now = clock.now.advanced(by: .seconds(119))
        _ = await p.take()
        #expect(p.runs == 1, "119 s: the started read is reused")
        p.start()
        #expect(p.runs == 2)
        clock.now = clock.now.advanced(by: .seconds(120))
        _ = await p.take()
        #expect(p.runs == 3, "120 s: a new read starts")
    }

    @Test("The wait spinner shows only with no poster and no frame, after the delay")
    func waitSpinnerRule() {
        #expect(WalkthroughLayout.waitSpinnerDelay == .milliseconds(500))
        #expect(!WalkthroughLayout.showsWaitSpinner(hasPoster: false, isReady: false, delayElapsed: false), "no flash before 0.5 s")
        #expect(WalkthroughLayout.showsWaitSpinner(hasPoster: false, isReady: false, delayElapsed: true))
        #expect(!WalkthroughLayout.showsWaitSpinner(hasPoster: true, isReady: false, delayElapsed: true), "the poster covers the fill")
        #expect(!WalkthroughLayout.showsWaitSpinner(hasPoster: false, isReady: true, delayElapsed: true), "a frame covers the fill")
        #expect(!WalkthroughLayout.showsWaitSpinner(hasPoster: false, isReady: false, delayElapsed: true, isSettledEmpty: true), "a dead or empty slot never spins")
    }
}
