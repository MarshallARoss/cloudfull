//
//  AdGateRetryTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// Records the usage keys in order, so a test sees `ads.state` go from one value to the next.
@MainActor
final class GateLog {
    var counts: [String] = []
    var facts: [(key: String, value: String)] = []

    var usage: AdUsage {
        AdUsage(count: { [self] key in counts.append(key) },
                fact: { [self] key, value in facts.append((key, value)) })
    }

    func values(_ key: String) -> [String] { facts.filter { $0.key == key }.map(\.value) }
}

/// A sink that says it is Meta's, so `ads.sinks` shows when the SDKs started.
@MainActor
final class GateSink: AdSink {
    var started: [AdKeys] = []
    var events: [AdEvent] = []
    func start(keys: AdKeys) { started.append(keys) }
    func send(_ event: AdEvent) { events.append(event) }
    var network: AdNetwork? { .meta }
}

/// Answers the AppTransaction reads in order, then repeats the last answer. A gated sleep waits
/// until `releaseAll()` runs.
@MainActor
final class GateReadProbe {
    private let answers: [AppTransactionFacts?]
    private(set) var reads = 0
    private(set) var sleeps: [Duration] = []
    var gated = false
    private var held: [CheckedContinuation<Void, Never>] = []

    init(_ answers: [AppTransactionFacts?]) { self.answers = answers }

    func read() async -> AppTransactionFacts? {
        let answer = answers[min(reads, answers.count - 1)]
        reads += 1
        return answer
    }

    func sleep(_ duration: Duration) async {
        sleeps.append(duration)
        if gated { await withCheckedContinuation { held.append($0) } }
    }

    func releaseAll() {
        gated = false
        let all = held
        held = []
        for continuation in all { continuation.resume() }
    }
}

/// Yields until `condition` holds, at most 100_000 turns, so a broken build fails an expectation
/// and does not hang the run.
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

/// One launch with fake providers, one sink, a usage log and a scripted AppTransaction read.
@MainActor
private final class GateRig {
    let fixedNow = gateFixedNow
    let keys = AdKeys(metaAppID: "1", metaClientToken: "t", tiktokAppID: "2", tiktokAccessToken: "a",
                      hasFirebaseConfig: true, tiktokAppleAppID: "3")
    let defaults: UserDefaults
    let log: GateLog
    let sink: GateSink
    let read: GateReadProbe
    let region = RegionProbe()
    let events: AdEvents
    var appleAdsStarts = 0
    /// What the fake storefront read answers.
    var storefrontCode: String?
    var done = false
    var task: Task<Void, Never>?

    static let schedule: [Duration] = [.seconds(2), .seconds(5)]

    init(reads: [AppTransactionFacts?]) {
        let defaults = UserDefaults(suiteName: "AdGateRetryTests.\(UUID().uuidString)")!
        let log = GateLog()
        let sink = GateSink()
        let probe = GateReadProbe(reads)
        self.defaults = defaults
        self.log = log
        self.sink = sink
        self.read = probe
        self.events = AdEvents(defaults: defaults, now: { gateFixedNow }, makeSinks: { _ in [sink] },
                               usage: log.usage, retrySchedule: Self.schedule, sleep: { await probe.sleep($0) })
        region.decision = .allowed
    }

    static func goodInput() -> AdGateInput {
        AdGateInput(isReleaseBuild: true, isOfficialBuild: true, isSimulator: false, isRunningTests: false,
                    debugOverride: false, hasAnyKeys: true, appTransaction: nil, regionAllowsSDKs: false)
    }

    func start(input givenInput: AdGateInput? = nil) {
        let input = givenInput ?? GateRig.goodInput()
        task = Task { @MainActor in
            await self.events.launch(input: input, keys: self.keys,
                                appTransaction: { await self.read.read() },
                                region: { self.region.decision },
                                regionChanges: { self.region.changes() },
                                storefront: { self.storefrontCode },
                                startAppleAds: { self.appleAdsStarts += 1 })
            self.done = true
        }
    }

    /// Ends every wait the launch may still be in, so no task is left behind.
    func finish() async {
        read.releaseAll()
        await settle { self.done }
        task?.cancel()
    }

    func fact(id: UInt64 = 1) -> AdPurchaseFact {
        AdPurchaseFact(kind: .lifetime, transactionID: id, purchaseDate: fixedNow.addingTimeInterval(-60),
                       price: Decimal(string: "9.99"), currencyCode: "USD")
    }

    var sentEventNames: [String] { sink.events.map(\.usageName) }
}

private let gateFixedNow = Date(timeIntervalSince1970: 1_800_000_000)
private let productionTx = AppTransactionFacts(environment: .production, originalAppVersion: "1.1",
                                               originalPurchaseDate: nil, isVerified: true)
private let sandboxTx = AppTransactionFacts(environment: .sandbox, originalAppVersion: "1.1",
                                            originalPurchaseDate: nil, isVerified: true)

/// A failed AppTransaction read is "not known yet": the launch decision waits for a late answer.
@Suite("AdGateRetryTests", .serialized)
@MainActor
struct AdGateRetryTests {

    @Test("A later timed read gives a production AppTransaction: the gate opens in the same launch")
    func lateReadOpensTheGate() async {
        let rig = GateRig(reads: [nil, productionTx])
        rig.start()
        await settle { rig.done }
        #expect(rig.done)
        #expect(rig.sink.started == [rig.keys])
        #expect(rig.events.isSending)
        #expect(rig.appleAdsStarts == 1)
        #expect(rig.log.values("ads.state") == ["offGate", "on"])
        #expect(rig.log.values("ads.sinks") == ["none", "meta"])
        #expect(rig.log.values("ads.gateRead") == ["failed", "late"])
        #expect(rig.read.reads == 2)
        #expect(rig.read.sleeps == [.seconds(2)])
        await rig.finish()
    }

    @Test("The first read succeeds: no sleep, ads.gateRead is first")
    func firstReadSucceeds() async {
        let rig = GateRig(reads: [productionTx])
        rig.start()
        await settle { rig.done }
        #expect(rig.done)
        #expect(rig.read.sleeps.isEmpty)
        #expect(rig.read.reads == 1)
        #expect(rig.log.values("ads.gateRead") == ["first"])
        #expect(rig.log.values("ads.state") == ["on"])
        #expect(rig.sink.started.count == 1)
        #expect(rig.appleAdsStarts == 1)
        await rig.finish()
    }

    @Test("During the wait nothing starts, ads.state stays offGate, the referrer stays, and a purchase is held")
    func nothingChangesDuringTheWait() async {
        let rig = GateRig(reads: [nil, productionTx])
        rig.defaults.set("https://example.com", forKey: "source_url")
        rig.defaults.set("quick action", forKey: "refer")
        rig.read.gated = true
        rig.start()
        await settle { rig.read.sleeps.count == 1 }
        await idle()
        #expect(rig.read.sleeps.count == 1)
        #expect(rig.read.reads == 1)
        #expect(!rig.done)
        #expect(rig.sink.started.isEmpty)
        #expect(!rig.events.isSending)
        #expect(rig.appleAdsStarts == 0)
        #expect(rig.log.values("ads.state") == ["offGate"])
        #expect(rig.log.values("ads.sinks") == ["none"])
        #expect(rig.defaults.string(forKey: "source_url") == "https://example.com")
        #expect(rig.defaults.string(forKey: "refer") == "quick action")
        rig.events.purchased(rig.fact())
        rig.events.paywallShown()
        #expect(rig.log.counts == ["ads.purchase.heldEarly"])
        #expect(rig.sink.events.isEmpty)
        await rig.finish()
        #expect(rig.done)
    }

    @Test("Every timed read fails, then the store code offers a production AppTransaction: the held purchase is sent once")
    func offerAfterAllReadsFailed() async {
        let rig = GateRig(reads: [nil])
        rig.start()
        await settle { rig.read.reads == 1 + GateRig.schedule.count }
        await idle()
        #expect(rig.read.reads == 1 + GateRig.schedule.count)
        #expect(rig.read.sleeps == GateRig.schedule)
        #expect(!rig.done)
        rig.events.purchased(rig.fact())
        rig.events.paywallShown()
        #expect(rig.sink.events.isEmpty)
        rig.events.offerAppTransaction(productionTx)
        await settle { rig.done }
        #expect(rig.done)
        #expect(rig.sink.started.count == 1)
        #expect(rig.read.reads == 1 + GateRig.schedule.count)
        #expect(rig.log.counts == ["ads.purchase.heldEarly", "ads.purchase.sent", "ads.paid.notFirst"])
        #expect(rig.sentEventNames == ["paywallShown", "lifetimePurchased"])
        #expect(rig.log.values("ads.gateRead") == ["failed", "late"])
        await rig.finish()
    }

    @Test("A held first payment sends Purchase and then Paid once when the late answer opens the gate")
    func heldFirstPaymentSendsPaidAfterLateOpen() async {
        let rig = GateRig(reads: [nil])
        rig.start()
        await settle { rig.read.reads == 1 + GateRig.schedule.count }
        await idle()
        // FirstPayment.note runs before AdEvents.purchased in the app: the marker is set first.
        rig.defaults.set("1", forKey: FirstPayment.markerKey)
        rig.events.purchased(rig.fact())
        rig.events.paywallShown()
        #expect(rig.sink.events.isEmpty)
        rig.events.offerAppTransaction(productionTx)
        await settle { rig.done }
        #expect(rig.done)
        #expect(rig.log.counts == ["ads.purchase.heldEarly", "ads.purchase.sent", "ads.paid.accepted"])
        #expect(rig.sentEventNames == ["paywallShown", "lifetimePurchased", "paid"])
        // A second offer of the same transaction sends nothing more.
        rig.events.purchased(rig.fact())
        await idle()
        #expect(rig.sentEventNames == ["paywallShown", "lifetimePurchased", "paid"])
        await rig.finish()
    }

    @Test("A late sandbox AppTransaction closes the gate as before: no sink, held purchase forgotten, referrer cleared")
    func lateSandboxClosesTheGate() async {
        let rig = GateRig(reads: [nil, sandboxTx])
        rig.defaults.set("https://example.com", forKey: "source_url")
        rig.defaults.set("quick action", forKey: "refer")
        rig.read.gated = true
        rig.start()
        await settle { rig.read.sleeps.count == 1 }
        rig.events.purchased(rig.fact())
        rig.events.paywallShown()
        rig.read.releaseAll()
        await settle { rig.done }
        #expect(rig.done)
        #expect(rig.sink.started.isEmpty)
        #expect(rig.sink.events.isEmpty)
        #expect(!rig.events.isSending)
        #expect(rig.appleAdsStarts == 0)
        #expect(rig.log.counts == ["ads.purchase.heldEarly", "ads.purchase.off"])
        #expect(rig.defaults.object(forKey: "source_url") == nil)
        #expect(rig.defaults.object(forKey: "refer") == nil)
        #expect(rig.log.values("ads.gateRead") == ["failed", "late"])
        #expect(rig.log.values("ads.state").last == "offGate")
        await rig.finish()
    }

    @Test("A debug override with a failed read does not wait and does not sleep")
    func debugOverrideDoesNotWait() async {
        let rig = GateRig(reads: [nil])
        var input = GateRig.goodInput()
        input.debugOverride = true
        rig.start(input: input)
        await settle { rig.done }
        #expect(rig.done)
        #expect(rig.read.sleeps.isEmpty)
        #expect(rig.read.reads == 1)
        #expect(rig.log.values("ads.gateRead") == ["failed"])
        await rig.finish()
    }

    @Test("A failed static check reads nothing and sleeps never; a later offer starts nothing")
    func staticFailureNeverWaits() async {
        let rig = GateRig(reads: [nil])
        var input = GateRig.goodInput()
        input.isSimulator = true
        rig.start(input: input)
        await settle { rig.done }
        #expect(rig.done)
        #expect(rig.read.reads == 0)
        #expect(rig.read.sleeps.isEmpty)
        #expect(rig.log.values("ads.gateRead").isEmpty)
        rig.events.offerAppTransaction(productionTx)
        await idle()
        #expect(rig.sink.started.isEmpty)
        #expect(!rig.events.isSending)
        #expect(rig.appleAdsStarts == 0)
        await rig.finish()
    }

    @Test("An offer before the launch plus a failed first read: the offer is used with no sleep")
    func offerBeforeLaunch() async {
        let rig = GateRig(reads: [nil])
        rig.events.offerAppTransaction(productionTx)
        rig.start()
        await settle { rig.done }
        #expect(rig.done)
        #expect(rig.read.sleeps.isEmpty)
        #expect(rig.read.reads == 1)
        #expect(rig.sink.started.count == 1)
        #expect(rig.log.values("ads.gateRead") == ["failed", "late"])
        await rig.finish()
    }

    @Test("A late answer with an unknown storefront still waits for the storefront, then starts the sinks")
    func lateAnswerThenUnknownStorefront() async {
        let rig = GateRig(reads: [nil, productionTx])
        rig.region.decision = .unknown
        rig.start()
        await settle { rig.events.waitingForRegion }
        #expect(rig.events.waitingForRegion)
        #expect(!rig.done)
        #expect(rig.sink.started.isEmpty)
        #expect(rig.log.values("ads.state").last == "waiting")
        #expect(rig.log.values("ads.gateRead") == ["failed", "late"])
        rig.region.tick(.allowed)
        await settle { rig.done }
        #expect(rig.done)
        #expect(rig.sink.started.count == 1)
        #expect(rig.events.isSending)
        #expect(rig.log.values("ads.state").last == "on")
        await rig.finish()
    }

    @Test("During the wait the storefront fact is written")
    func storefrontIsWrittenDuringTheWait() async {
        let rig = GateRig(reads: [nil, productionTx])
        rig.storefrontCode = "USA"
        rig.read.gated = true
        rig.start()
        await settle { rig.read.sleeps.count == 1 }
        await settle { rig.log.values("storefront") == ["USA"] }
        #expect(rig.log.values("storefront") == ["USA"])
        #expect(!rig.done)
        #expect(rig.log.values("ads.state") == ["offGate"])
        await rig.finish()
    }

    @Test("A late production answer in an off region: Apple Ads starts, no sink starts, the held purchase is off, the referrer is cleared")
    func lateAnswerInAnOffRegion() async {
        let rig = GateRig(reads: [nil, productionTx])
        rig.region.decision = .off
        rig.defaults.set("https://example.com", forKey: "source_url")
        rig.defaults.set("quick action", forKey: "refer")
        rig.read.gated = true
        rig.start()
        await settle { rig.read.sleeps.count == 1 }
        rig.events.purchased(rig.fact())
        #expect(rig.defaults.string(forKey: "source_url") == "https://example.com")
        rig.read.releaseAll()
        await settle { rig.done }
        #expect(rig.done)
        #expect(rig.appleAdsStarts == 1)
        #expect(rig.sink.started.isEmpty)
        #expect(!rig.events.isSending)
        #expect(rig.log.values("ads.state").last == "offRegion")
        #expect(rig.log.counts == ["ads.purchase.heldEarly", "ads.purchase.off"])
        #expect(rig.defaults.object(forKey: "source_url") == nil)
        #expect(rig.defaults.object(forKey: "refer") == nil)
        await rig.finish()
    }
}
