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

    func sleep(_ duration: Duration) async { sleeps.append(duration) }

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
        // A later start reads again.
        await resolver.start(write: { probe.write($0) })?.value
        #expect(probe.reads == 2 * (1 + InstallChannelResolver.retrySchedule.count))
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
        #expect(probe.writes.last == "appStore")
        #expect(resolver.cached == "appStore")
    }

    @Test func environmentMapping() {
        #expect(InstallChannelResolver.channel(for: .production) == "appStore")
        #expect(InstallChannelResolver.channel(for: .sandbox) == "testFlight")
        #expect(InstallChannelResolver.channel(for: .xcode) == "debug")
        #expect(InstallChannelResolver.channel(for: AppStore.Environment(rawValue: "other")) == "unknown")
    }
}
