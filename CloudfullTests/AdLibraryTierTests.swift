//
//  AdLibraryTierTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The library size tier events: yes/no tiers, once per install, never the exact count.
@Suite("AdLibraryTierTests", .serialized)
@MainActor
struct AdLibraryTierTests {

    private let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)
    private let allKeys = AdKeys(metaAppID: "1", metaClientToken: "t", tiktokAppID: "2", tiktokAccessToken: "a",
                                 hasFirebaseConfig: true, tiktokAppleAppID: "3")
    private let on = AdGateResult(sdksMayStart: true, appleAdsMayRun: true)
    private let off = AdGateResult(sdksMayStart: false, appleAdsMayRun: false)
    private let suites = DefaultsSuiteCleanup()

    private func makeSuite() -> UserDefaults { suites.make("AdLibraryTierTests") }

    private func events(_ defaults: UserDefaults, sink: FakeAdSink, log: AdUsageLog,
                        gate: AdGateResult? = nil) -> AdEvents {
        let result = AdEvents(defaults: defaults, now: { fixedNow }, makeSinks: { _ in [sink] }, usage: log.usage)
        result.apply(gate ?? on, keys: allKeys)
        return result
    }

    private func tiers(_ sink: FakeAdSink) -> [AdLibraryTier] {
        sink.events.compactMap { if case .libraryTier(let t) = $0 { return t } else { return nil } }
    }

    @Test("Each tier boundary: one below sends nothing for that tier, the threshold sends it",
          arguments: [(4_999, 5_000, AdLibraryTier.over5k), (9_999, 10_000, .over10k), (24_999, 25_000, .over25k),
                      (49_999, 50_000, .over50k), (99_999, 100_000, .over100k)])
    func boundary(below: Int, at: Int, tier: AdLibraryTier) {
        let sinkBelow = FakeAdSink()
        events(makeSuite(), sink: sinkBelow, log: AdUsageLog()).checkLibraryTiers(count: below)
        #expect(!tiers(sinkBelow).contains(tier))

        let sinkAt = FakeAdSink()
        events(makeSuite(), sink: sinkAt, log: AdUsageLog()).checkLibraryTiers(count: at)
        #expect(tiers(sinkAt).contains(tier))
    }

    @Test("A small library sends nothing")
    func small() {
        let sink = FakeAdSink()
        events(makeSuite(), sink: sink, log: AdUsageLog()).checkLibraryTiers(count: 120)
        #expect(tiers(sink).isEmpty)
    }

    @Test("A library meets every tier up to its size")
    func manyTiers() {
        let sink = FakeAdSink()
        events(makeSuite(), sink: sink, log: AdUsageLog()).checkLibraryTiers(count: 60_000)
        #expect(tiers(sink) == [.over5k, .over10k, .over25k, .over50k])
        let sinkHuge = FakeAdSink()
        events(makeSuite(), sink: sinkHuge, log: AdUsageLog()).checkLibraryTiers(count: 250_000)
        #expect(tiers(sinkHuge) == AdLibraryTier.allCases)
    }

    @Test("Each tier is sent once per install, also after a new launch")
    func oncePerInstall() {
        let defaults = makeSuite()
        let sink = FakeAdSink()
        let first = events(defaults, sink: sink, log: AdUsageLog())
        first.checkLibraryTiers(count: 12_000)
        first.checkLibraryTiers(count: 12_000)
        #expect(tiers(sink) == [.over5k, .over10k])
        let again = FakeAdSink()
        events(defaults, sink: again, log: AdUsageLog()).checkLibraryTiers(count: 12_000)
        #expect(again.events.isEmpty)
    }

    @Test("A library that grows later sends only the new tier")
    func growth() {
        let defaults = makeSuite()
        let sink = FakeAdSink()
        events(defaults, sink: sink, log: AdUsageLog()).checkLibraryTiers(count: 6_000)
        let later = FakeAdSink()
        events(defaults, sink: later, log: AdUsageLog()).checkLibraryTiers(count: 51_000)
        #expect(tiers(sink) == [.over5k])
        #expect(tiers(later) == [.over10k, .over25k, .over50k])
    }

    @Test("No full access (count nil) sends nothing and marks nothing")
    func limitedAccess() {
        let defaults = makeSuite()
        let sink = FakeAdSink()
        let e = events(defaults, sink: sink, log: AdUsageLog())
        e.checkLibraryTiers(count: nil)
        #expect(sink.events.isEmpty)
        #expect(defaults.stringArray(forKey: AdEvents.libraryTiersSentKey) == nil)
        // Full access later: the tier still goes out.
        e.checkLibraryTiers(count: 7_000)
        #expect(tiers(sink) == [.over5k])
    }

    @Test("A closed gate or an undecided launch sends nothing and marks nothing")
    func gateClosed() {
        let defaults = makeSuite()
        let sink = FakeAdSink()
        events(defaults, sink: sink, log: AdUsageLog(), gate: off).checkLibraryTiers(count: 70_000)
        #expect(sink.events.isEmpty)
        #expect(defaults.stringArray(forKey: AdEvents.libraryTiersSentKey) == nil)
        // No launch decision yet (Debug, tests, forks never apply the gate).
        let undecided = AdEvents(defaults: defaults, now: { fixedNow }, makeSinks: { _ in [sink] }, usage: AdUsageLog().usage)
        undecided.checkLibraryTiers(count: 70_000)
        #expect(sink.events.isEmpty)
    }

    @Test("The exact count never appears in an event or a usage key")
    func noExactCount() {
        let sink = FakeAdSink()
        let log = AdUsageLog()
        events(makeSuite(), sink: sink, log: log).checkLibraryTiers(count: 61_237)
        let text = String(describing: sink.events) + log.counts.joined() + String(describing: log.facts)
        #expect(!text.contains("61237"))
        #expect(!text.contains("61_237"))
        for event in sink.events {
            if case .libraryTier = event {} else if event == .photosAllowed {} else { Issue.record("not a tier event") }
        }
    }

    @Test("Usage keys: one send key per tier and one per network, nothing else")
    func usageKeys() {
        let log = AdUsageLog()
        events(makeSuite(), sink: FakeAdSink(), log: log).checkLibraryTiers(count: 11_000)
        #expect(log.counts.filter { $0.hasPrefix("ads.libraryTier.") } ==
                ["ads.libraryTier.Over5k.sent", "ads.libraryTier.Over10k.sent"])
    }

    @Test("The names for each network come from one table")
    func names() {
        let expected: [(AdLibraryTier, Int, String, String, String)] = [
            (.over5k, 5_000, "LibraryOver5k", "library_over_5k", "LibraryOver5k"),
            (.over10k, 10_000, "LibraryOver10k", "library_over_10k", "LibraryOver10k"),
            (.over25k, 25_000, "LibraryOver25k", "library_over_25k", "LibraryOver25k"),
            (.over50k, 50_000, "LibraryOver50k", "library_over_50k", "LibraryOver50k"),
            (.over100k, 100_000, "LibraryOver100k", "library_over_100k", "LibraryOver100k"),
        ]
        for (tier, threshold, meta, firebase, tiktok) in expected {
            #expect(tier.threshold == threshold)
            #expect(tier.metaName == meta)
            #expect(tier.firebaseName == firebase)
            #expect(tier.tiktokName == tiktok)
            #expect(AdEventMap.meta(.libraryTier(tier)) == .libraryTier(tier))
            #expect(AdEventMap.firebase(.libraryTier(tier)) == .libraryTier(tier))
            #expect(AdEventMap.tiktok(.libraryTier(tier)) == tiktok)
        }
    }

    private func photosEvents(_ sink: FakeAdSink) -> Int { sink.events.filter { $0 == .photosAllowed }.count }

    @Test("Full access sends Photos allowed once, also with a small library and after a new launch")
    func photosAllowedOnce() {
        let defaults = makeSuite()
        let sink = FakeAdSink()
        let log = AdUsageLog()
        let e = events(defaults, sink: sink, log: log)
        e.checkLibraryTiers(count: 40)
        e.checkLibraryTiers(count: 40)
        #expect(photosEvents(sink) == 1)
        #expect(log.counts.filter { $0 == "ads.photosAllowed.sent" }.count == 1)
        let again = FakeAdSink()
        events(defaults, sink: again, log: AdUsageLog()).checkLibraryTiers(count: 41)
        #expect(photosEvents(again) == 0)
    }

    @Test("Limited or denied access (nil) sends no Photos allowed; limited then full sends one")
    func photosAllowedLimitedThenFull() {
        let defaults = makeSuite()
        let sink = FakeAdSink()
        let e = events(defaults, sink: sink, log: AdUsageLog())
        e.checkLibraryTiers(count: nil)
        #expect(sink.events.isEmpty)
        e.checkLibraryTiers(count: 900)
        e.checkLibraryTiers(count: 900)
        #expect(photosEvents(sink) == 1)
    }

    @Test("A closed gate sends no Photos allowed and does not mark it")
    func photosAllowedGateClosed() {
        let defaults = makeSuite()
        let sink = FakeAdSink()
        events(defaults, sink: sink, log: AdUsageLog(), gate: off).checkLibraryTiers(count: 900)
        #expect(sink.events.isEmpty)
        #expect(!defaults.bool(forKey: AdEvents.photosAllowedSentKey))
    }

    @Test("Photos allowed: names, no value, no conversion step")
    func photosAllowedNames() {
        #expect(AdEventMap.tiktok(.photosAllowed) == "PhotosAllowed")
        #expect(AdEventMap.meta(.photosAllowed) == .photosAllowed)
        #expect(AdEventMap.firebase(.photosAllowed) == .photosAllowed)
        #expect(AdEvent.photosAllowed.usageName == "photosAllowed")
        #expect(AdConversionSchema.fact(for: .photosAllowed).isEmpty)
    }

    @Test("A tier is never a conversion step")
    func conversionSchemaUntouched() {
        for tier in AdLibraryTier.allCases {
            #expect(AdConversionSchema.fact(for: .libraryTier(tier)).isEmpty)
        }
    }

    @Test("The TikTok sink sends the tier name with no value and no currency")
    func tiktokNoValue() {
        var tracked: [(String, [String: Any])] = []
        let hooks = TikTokHooks(initialize: { _, _ in true },
                                track: { name, props in tracked.append((name, props)) },
                                blockScreenshots: { true })
        let sink = TikTokAdSink(hooks: hooks, usage: AdUsageLog().usage)
        sink.start(keys: allKeys)
        sink.send(.libraryTier(.over50k))
        #expect(tracked.count == 1)
        #expect(tracked.first?.0 == "LibraryOver50k")
        #expect(tracked.first?.1.isEmpty == true)
    }
}
