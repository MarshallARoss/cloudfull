//
//  LateValueTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// Answers the reads in order, then repeats the last answer; records every sleep.
/// A gated sleep waits until `releaseAll()` runs. Every helper that waits is bounded,
/// so a broken `LateValue` fails an expectation instead of hanging the run.
@MainActor
final class LateProbe {
    private let answers: [Int?]
    private(set) var reads = 0
    private(set) var sleeps: [Duration] = []
    var gated = false
    private var held: [CheckedContinuation<Void, Never>] = []

    init(_ answers: [Int?]) { self.answers = answers }

    func read() async -> Int? {
        let answer = answers[min(reads, answers.count - 1)]
        reads += 1
        return answer
    }

    func sleep(_ duration: Duration) async {
        sleeps.append(duration)
        if gated { await withCheckedContinuation { held.append($0) } }
    }

    /// Opens the gate and lets every held sleep go.
    func releaseAll() {
        gated = false
        let all = held
        held = []
        for continuation in all { continuation.resume() }
    }

    func value() -> LateValue<Int> { LateValue<Int>(sleep: { await self.sleep($0) }) }
}

/// Where a running wait leaves its answer.
@MainActor
final class WaitBox {
    var finished = false
    var result: Int?
}

/// Runs `wait` in a task. The caller always cancels the task at the end.
@MainActor
private func startWait(_ late: LateValue<Int>, schedule: [Duration], probe: LateProbe, box: WaitBox) -> Task<Void, Never> {
    Task { @MainActor in
        box.result = await late.wait(schedule: schedule, read: { await probe.read() })
        box.finished = true
    }
}

/// Yields until `condition` holds, at most 100_000 turns. Returns whether it held.
@MainActor
@discardableResult
private func settle(_ condition: () -> Bool) async -> Bool {
    var turns = 0
    while !condition(), turns < 100_000 {
        await Task.yield()
        turns += 1
    }
    return condition()
}

/// Yields a fixed number of turns, to show that something does NOT happen.
@MainActor
private func idle(turns: Int = 2_000) async {
    for _ in 0..<turns { await Task.yield() }
}

/// A late value: timed reads and offers.
@Suite("LateValueTests", .serialized)
@MainActor
struct LateValueTests {

    @Test func offeredBeforeWaitReturnsAtOnce() async {
        let probe = LateProbe([nil])
        let late = probe.value()
        late.offer(7)
        let result = await late.wait(schedule: [.seconds(2)], read: { await probe.read() })
        #expect(result == 7)
        #expect(probe.reads == 0)
        #expect(probe.sleeps.isEmpty)
    }

    @Test func firstTimedReadGivesTheValue() async {
        let probe = LateProbe([5])
        let late = probe.value()
        let box = WaitBox()
        let task = startWait(late, schedule: [.seconds(2)], probe: probe, box: box)
        await settle { box.finished }
        #expect(box.finished)
        #expect(box.result == 5)
        #expect(probe.sleeps == [.seconds(2)])
        #expect(probe.reads == 1)
        task.cancel()
    }

    @Test func everyTimedReadFailsThenAnOfferEndsTheWait() async {
        let probe = LateProbe([nil])
        let late = probe.value()
        let schedule: [Duration] = [.seconds(1), .seconds(2), .seconds(3)]
        let box = WaitBox()
        let task = startWait(late, schedule: schedule, probe: probe, box: box)
        await settle { probe.reads == schedule.count }
        await idle()
        #expect(probe.reads == schedule.count)
        #expect(probe.sleeps == schedule)
        #expect(!box.finished)
        late.offer(9)
        await settle { box.finished }
        #expect(box.finished)
        #expect(box.result == 9)
        #expect(probe.reads == schedule.count)
        task.cancel()
    }

    @Test func offerDuringASleepReturnsAtOnce() async {
        let probe = LateProbe([nil])
        probe.gated = true
        let late = probe.value()
        let box = WaitBox()
        let task = startWait(late, schedule: [.seconds(2)], probe: probe, box: box)
        await settle { probe.sleeps.count == 1 }
        #expect(!box.finished)
        late.offer(4)
        await settle { box.finished }
        #expect(box.finished)
        #expect(box.result == 4)
        #expect(probe.reads == 0)
        probe.releaseAll()
        await idle()
        // The timer stopped with the wait: the released sleep caused no read.
        #expect(probe.reads == 0)
        task.cancel()
    }

    @Test func cancelledTaskGetsNil() async {
        let probe = LateProbe([nil])
        probe.gated = true
        let late = probe.value()
        let box = WaitBox()
        let task = startWait(late, schedule: [.seconds(2)], probe: probe, box: box)
        await settle { probe.sleeps.count == 1 }
        task.cancel()
        await settle { box.finished }
        #expect(box.finished)
        #expect(box.result == nil)
        probe.releaseAll()
        await idle()
        #expect(probe.reads == 0)
    }

    @Test func secondWaitAfterTheFirstWorks() async {
        let probe = LateProbe([nil, 3, 8])
        let late = probe.value()
        let first = WaitBox()
        let task1 = startWait(late, schedule: [.seconds(1), .seconds(2)], probe: probe, box: first)
        await settle { first.finished }
        #expect(first.result == 3)
        let second = WaitBox()
        let task2 = startWait(late, schedule: [.seconds(1)], probe: probe, box: second)
        await settle { second.finished }
        #expect(second.finished)
        #expect(second.result == 8)
        #expect(probe.reads == 3)
        task1.cancel()
        task2.cancel()
    }
}
