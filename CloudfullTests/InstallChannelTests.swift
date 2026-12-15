//
//  InstallChannelTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
import StoreKit
@testable import Cloudfull

/// Answers the reads in order, then repeats the last answer; records every sleep.
@MainActor
final class ChannelProbe {
    private var answers: [String?]
    private(set) var reads = 0
    private(set) var sleeps: [Duration] = []
    private(set) var writes: [String] = []

    init(_ answers: [String?]) { self.answers = answers }

    func read() async -> String? {
        let answer = answers[min(reads, answers.count - 1)]
        reads += 1
        return answer
    }

    /// When true, the next sleep waits until `release()` runs. `release()` turns
    /// it off, so a loop that goes on by mistake fails an expectation instead of
    /// hanging the test run.
    var gated = false
    private var waiting: CheckedContinuation<Void, Never>?
    var isSleeping: Bool { waiting != nil }

    func sleep(_ duration: Duration) async {
        sleeps.append(duration)
        if gated { await withCheckedContinuation { waiting = $0 } }
    }

    func release() {
        gated = false
        waiting?.resume()
        waiting = nil
    }

    /// Bounded, so a loop that never sleeps fails an expectation instead of hanging.
    func waitUntilSleeping() async {
        var turns = 0
        while !isSleeping, turns < 100_000 {
            await Task.yield()
            turns += 1
        }
    }

    func write(_ value: String) { writes.append(value) }

    func resolver() -> InstallChannelResolver {
        InstallChannelResolver(read: { await self.read() }, sleep: { await self.sleep($0) })
    }
}

/// The install channel read: a failed read is tried again in the same launch.
@Suite("InstallChannelTests", .serialized)
@MainActor
struct InstallChannelTests {

    @Test func firstReadSucceeds() async {
        let probe = ChannelProbe(["appStore"])
        let resolver = probe.resolver()
        await resolver.start(write: { probe.write($0) })?.value
        #expect(probe.writes == ["appStore"])
        #expect(resolver.cached == "appStore")
        #expect(probe.reads == 1)
        #expect(probe.sleeps.isEmpty)
    }

    @Test func secondReadSucceeds() async {
        let probe = ChannelProbe([nil, "appStore"])
        let resolver = probe.resolver()
        await resolver.start(write: { probe.write($0) })?.value
        #expect(probe.writes == ["unknown", "appStore"])
        #expect(resolver.cached == "appStore")
        #expect(probe.reads == 2)
        #expect(probe.sleeps == [.seconds(2)])
    }

    @Test func allReadsFailThenStopAndCacheNothing() async {
        let probe = ChannelProbe([nil])
        let resolver = probe.resolver()
        await resolver.start(write: { probe.write($0) })?.value
        #expect(probe.writes == ["unknown"])
        #expect(probe.reads == 1 + InstallChannelResolver.retrySchedule.count)
        #expect(probe.sleeps == InstallChannelResolver.retrySchedule)
        #expect(resolver.cached == nil)
        // A later start reads again, once (no timed loop after the retries ran out).
        await resolver.start(write: { probe.write($0) })?.value
        #expect(probe.reads == 2 + InstallChannelResolver.retrySchedule.count)
    }

    @Test func cachedValueReadsNothing() async {
        let probe = ChannelProbe(["testFlight"])
        let resolver = probe.resolver()
        await resolver.start(write: { probe.write($0) })?.value
        let second = resolver.start(write: { probe.write($0) })
        #expect(second == nil)
        #expect(probe.writes == ["testFlight", "testFlight"])
        #expect(probe.reads == 1)
    }

    @Test func twoStartsRunOneLoop() async {
        let probe = ChannelProbe([nil, "appStore"])
        let resolver = probe.resolver()
        let first = resolver.start(write: { probe.write($0) })
        let second = resolver.start(write: { probe.write($0) })
        await first?.value
        await second?.value
        #expect(probe.reads == 2)
        #expect(probe.sleeps == [.seconds(2)])
        #expect(probe.writes == ["unknown", "unknown", "appStore"])
        #expect(resolver.cached == "appStore")
    }

    @Test func startWhileLoopSleepsGetsTheLateValue() async {
        let probe = ChannelProbe([nil, "testFlight"])
        probe.gated = true
        let resolver = probe.resolver()
        var latest: [String] = []
        let first = resolver.start(write: { probe.write($0) })
        await probe.waitUntilSleeping()
        resolver.start(write: { latest.append($0) })
        probe.release()
        await first?.value
        #expect(latest == ["unknown", "testFlight"])
        #expect(probe.writes == ["unknown"])
        #expect(probe.reads == 2)
    }

    @Test func offerBeforeAnyStart() async {
        let probe = ChannelProbe([nil])
        let resolver = probe.resolver()
        resolver.offer("appStore")
        #expect(resolver.cached == "appStore")
        let task = resolver.start(write: { probe.write($0) })
        #expect(task == nil)
        #expect(probe.writes == ["appStore"])
        #expect(probe.reads == 0)
    }

    @Test func offerStopsARunningLoop() async {
        let probe = ChannelProbe([nil])
        probe.gated = true
        let resolver = probe.resolver()
        let task = resolver.start(write: { probe.write($0) })
        await probe.waitUntilSleeping()
        resolver.offer("appStore")
        probe.release()
        await task?.value
        #expect(probe.writes == ["unknown", "appStore"])
        #expect(probe.reads == 1)
        #expect(probe.sleeps == [.seconds(2)])
        #expect(resolver.cached == "appStore")
    }

    @Test func offerKeepsACachedValue() async {
        let probe = ChannelProbe(["testFlight"])
        let resolver = probe.resolver()
        await resolver.start(write: { probe.write($0) })?.value
        resolver.offer("appStore")
        #expect(resolver.cached == "testFlight")
        #expect(probe.writes == ["testFlight"])
    }

    @Test func offerIgnoresUnknownStrings() async {
        let probe = ChannelProbe([nil])
        let resolver = probe.resolver()
        resolver.start(write: { probe.write($0) })
        resolver.offer("unknown")
        resolver.offer("other")
        resolver.offer("")
        #expect(resolver.cached == nil)
        #expect(probe.writes.isEmpty)
    }

    @Test func afterExhaustionALaterStartReadsOnce() async {
        let probe = ChannelProbe([nil])
        let resolver = probe.resolver()
        await resolver.start(write: { probe.write($0) })?.value
        let readsAfterLoop = probe.reads
        let sleepsAfterLoop = probe.sleeps.count
        await resolver.start(write: { probe.write($0) })?.value
        #expect(probe.reads == readsAfterLoop + 1)
        #expect(probe.sleeps.count == sleepsAfterLoop)
        #expect(probe.writes == ["unknown", "unknown"])
        #expect(resolver.cached == nil)
    }

    @Test func afterExhaustionALaterReadCanStillSucceed() async {
        let probe = ChannelProbe(Array(repeating: nil, count: 1 + InstallChannelResolver.retrySchedule.count) + ["appStore"])
        let resolver = probe.resolver()
        await resolver.start(write: { probe.write($0) })?.value
        await resolver.start(write: { probe.write($0) })?.value
        #expect(probe.writes == ["unknown", "appStore"])
        #expect(resolver.cached == "appStore")
    }

    @Test func sessionEndedWithoutAppOpenedGetsTheChannel() {
        let name = "InstallChannelTests.\(UUID().uuidString)"
        let usage = Usage(defaults: UserDefaults(suiteName: name)!)
        usage.beginSession(cold: true)
        usage.endSession(by: "test")
        #expect(usage.current.facts["installChannel"] == "debug")   // a Debug build writes debug
    }

    @Test func environmentMapping() {
        #expect(InstallChannelResolver.channel(for: .production) == "appStore")
        #expect(InstallChannelResolver.channel(for: .sandbox) == "testFlight")
        #expect(InstallChannelResolver.channel(for: .xcode) == "debug")
        #expect(InstallChannelResolver.channel(for: AppStore.Environment(rawValue: "other")) == "unknown")
    }
}
