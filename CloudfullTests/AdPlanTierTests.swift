//
//  AdPlanTierTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The Apple plan events: yes/no tiers, cumulative, once per install, never a size.
@Suite("AdPlanTierTests", .serialized)
@MainActor
struct AdPlanTierTests {

    private let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)
    private let allKeys = AdKeys(metaAppID: "1", metaClientToken: "t", tiktokAppID: "2", tiktokAccessToken: "a",
                                 hasFirebaseConfig: true, tiktokAppleAppID: "3")
    private let on = AdGateResult(sdksMayStart: true, appleAdsMayRun: true)
    private let off = AdGateResult(sdksMayStart: false, appleAdsMayRun: false)
    private let suites = DefaultsSuiteCleanup()

    private static let gb = ICloudTier.bytesPerGB

    private func makeSuite() -> UserDefaults { suites.make("AdPlanTierTests") }

    private func events(_ defaults: UserDefaults, sink: FakeAdSink, log: AdUsageLog? = nil,
                        gate: AdGateResult? = nil, waiting: Bool = false) -> AdEvents {
        let result = AdEvents(defaults: defaults, now: { fixedNow }, makeSinks: { _ in [sink] }, usage: (log ?? AdUsageLog()).usage)
        result.apply(gate ?? on, keys: allKeys, waitingForRegion: waiting)
        return result
    }

    private func tiers(_ sink: FakeAdSink) -> [AdPlanTier] {
        sink.events.compactMap { if case .planTier(let t) = $0 { return t } else { return nil } }
    }

    @Test("Over the plan, not equal: 200 GB, 2 TB and 6 TB, each with one byte more; over 12 TB meets all three")
    func boundaries() {
        #expect(AdPlanTier.met(byBytes: 0).isEmpty)
        #expect(AdPlanTier.met(byBytes: 200 * Self.gb).isEmpty)
        #expect(AdPlanTier.met(byBytes: 200 * Self.gb + 1) == [.tb2])
        #expect(AdPlanTier.met(byBytes: 2_048 * Self.gb) == [.tb2])
        #expect(AdPlanTier.met(byBytes: 2_048 * Self.gb + 1) == [.tb2, .tb6])
        #expect(AdPlanTier.met(byBytes: 6_144 * Self.gb) == [.tb2, .tb6])
        #expect(AdPlanTier.met(byBytes: 6_144 * Self.gb + 1) == [.tb2, .tb6, .tb12])
        #expect(AdPlanTier.met(byBytes: 13_000 * Self.gb) == AdPlanTier.allCases)
    }

    @Test("Each tier goes once per install, also after a new launch; a library that grows sends only the new one")
    func oncePerInstallAndGrowth() {
        let defaults = makeSuite()
        let sink = FakeAdSink()
        let first = events(defaults, sink: sink)
        first.checkPlanTiers([.tb2])
        first.checkPlanTiers([.tb2])
        #expect(tiers(sink) == [.tb2])
        let again = FakeAdSink()
        events(defaults, sink: again).checkPlanTiers([.tb2])
        #expect(again.events.isEmpty)
        let later = FakeAdSink()
        events(defaults, sink: later).checkPlanTiers([.tb2, .tb6, .tb12])
        #expect(tiers(later) == [.tb6, .tb12])
    }

    @Test("A closed gate, an off region or a wait for the region marks nothing and sends later")
    func gateClosed() {
        let defaults = makeSuite()
        let sink = FakeAdSink()
        let closed = events(defaults, sink: sink, gate: off)
        closed.checkPlanTiers([.tb2])
        #expect(!closed.wantsPlanSize, "an off region never starts a read")
        let waiting = events(defaults, sink: sink, waiting: true)
        waiting.checkPlanTiers([.tb2])
        #expect(!waiting.wantsPlanSize)
        let undecided = AdEvents(defaults: defaults, now: { fixedNow }, makeSinks: { _ in [sink] }, usage: AdUsageLog().usage)
        undecided.checkPlanTiers([.tb2])
        #expect(!undecided.wantsPlanSize)
        #expect(tiers(sink).isEmpty)
        #expect(defaults.stringArray(forKey: AdEvents.planTiersSentKey) == nil)
        #expect(!defaults.bool(forKey: AdEvents.planSizeReadKey))
        let open = events(defaults, sink: sink)
        #expect(open.wantsPlanSize)
        open.checkPlanTiers([.tb2])
        #expect(tiers(sink) == [.tb2])
    }

    @Test("A small library sends nothing, and the read is not wanted again; the defaults hold no number")
    func smallLibrary() {
        let defaults = makeSuite()
        let sink = FakeAdSink()
        let log = AdUsageLog()
        let e = events(defaults, sink: sink, log: log)
        #expect(e.wantsPlanSize)
        e.checkPlanTiers(AdPlanTier.met(byBytes: 100 * Self.gb))
        #expect(tiers(sink).isEmpty)
        #expect(defaults.bool(forKey: AdEvents.planSizeReadKey))
        #expect(!e.wantsPlanSize)
        e.checkPlanTiers(AdPlanTier.met(byBytes: 3_000 * Self.gb))
        #expect(tiers(sink) == [.tb2, .tb6], "a library that grew still sends")
        #expect(defaults.stringArray(forKey: AdEvents.planTiersSentKey) == ["2TB", "6TB"])
        #expect(log.counts.filter { $0.hasPrefix("ads.planTier.") } == ["ads.planTier.2TB.sent", "ads.planTier.6TB.sent"])
    }

    @Test("The names of the three networks; no value, no parameters, never a conversion step")
    func names() {
        let expected: [(AdPlanTier, String, String, String)] = [
            (.tb2, "Needs2TBPlan", "needs_2tb_plan", "needs2TBPlan"),
            (.tb6, "Needs6TBPlan", "needs_6tb_plan", "needs6TBPlan"),
            (.tb12, "Needs12TBPlan", "needs_12tb_plan", "needs12TBPlan"),
        ]
        for (tier, meta, firebase, usage) in expected {
            #expect(tier.metaName == meta)
            #expect(tier.tiktokName == meta)
            #expect(tier.firebaseName == firebase)
            #expect(AdEvent.planTier(tier).usageName == usage)
            #expect(AdEventMap.meta(.planTier(tier)) == .planTier(tier))
            #expect(AdEventMap.firebase(.planTier(tier)) == .planTier(tier))
            #expect(AdEventMap.tiktok(.planTier(tier)) == meta)
            #expect(AdConversionSchema.fact(for: .planTier(tier)).isEmpty)
        }
        var tracked: [(String, [String: Any])] = []
        let hooks = TikTokHooks(initialize: { _, _ in true },
                                track: { name, props in tracked.append((name, props)) },
                                blockScreenshots: { true })
        let sink = TikTokAdSink(hooks: hooks, usage: AdUsageLog().usage)
        sink.start(keys: allKeys)
        sink.send(.planTier(.tb6))
        #expect(tracked.map(\.0) == ["Needs6TBPlan"])
        #expect(tracked.first?.1["value"] == nil && tracked.first?.1["currency"] == nil)
    }
}
