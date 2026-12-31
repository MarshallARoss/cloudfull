//
//  EarlyPlanSizeTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// When the early size read starts and pauses (a fake clock), and the one run it shares with the bin and the path.
@Suite("EarlyPlanSizeTests", .serialized)
@MainActor
struct EarlyPlanSizeTests {

    @MainActor private final class Rig {
        var starts = 0
        var running = false
        var mayRun: [Bool] = []
        var time = Date(timeIntervalSince1970: 1_800_000_000)
        lazy var size = EarlyPlanSize(start: { [unowned self] in starts += 1; running = true },
                                      setMayRun: { [unowned self] in mayRun.append($0) },
                                      isRunning: { [unowned self] in running })

        func tick(_ seconds: Int = 1, wants: Bool = true, allowed: Bool = true, scrolling: Bool = false) {
            for _ in 0..<seconds {
                size.tick(EarlyPlanSize.Conditions(wantsPlanSize: wants, allowed: allowed, isScrolling: scrolling), at: time)
                time += 1
            }
        }
    }

    @Test("Starts after 10 quiet seconds, not at 9")
    func startsAfterTenSeconds() {
        let rig = Rig()
        rig.tick(10)              // 0 to 9 seconds after the first quiet tick
        #expect(rig.starts == 0)
        rig.tick()
        #expect(rig.starts == 1)
        rig.tick(5)
        #expect(rig.starts == 1)
    }

    @Test("Anything on screen at second 8 (an overlay, a price, a sheet, the bin, the background) starts the count again")
    func notAllowedStartsAgain() {
        let rig = Rig()
        rig.tick(8)
        rig.tick(allowed: false)
        rig.tick(10)
        #expect(rig.starts == 0)
        rig.tick()
        #expect(rig.starts == 1)
    }

    @Test("It pauses while the person scrolls and while something is on screen, and goes on after")
    func pausesWhileScrolling() {
        let rig = Rig()
        rig.tick(11)
        #expect(rig.mayRun.last == true)
        rig.tick(scrolling: true)
        #expect(rig.mayRun.last == false)
        rig.tick()
        #expect(rig.mayRun.last == true)
        rig.tick(allowed: false)
        #expect(rig.mayRun.last == false)
    }

    @Test("Limited access and a closed gate never start; a gate that opens late does")
    func neverStarts() {
        let rig = Rig()
        rig.tick(30, allowed: false)       // limited access is never allowed
        rig.tick(30, wants: false)
        #expect(rig.starts == 0)
        #expect(!rig.size.ended)
        rig.tick(11)
        #expect(rig.starts == 1)
    }

    @Test("It ends for this process after one hand-over or failure, and when nothing wants the size any more")
    func ends() {
        let rig = Rig()
        rig.tick(11)
        rig.running = false       // handed over, failed or cancelled
        rig.tick()
        #expect(rig.size.ended)
        rig.tick(30)
        #expect(rig.starts == 1)

        let other = Rig()
        other.tick(11)
        other.tick(wants: false)
        #expect(other.size.ended)
        #expect(other.mayRun.last == false)
    }

    @Test("A fresh answer is handed over with no run, and that ends it")
    func freshAnswer() {
        var starts = 0
        let size = EarlyPlanSize(start: { starts += 1 }, setMayRun: { _ in }, isRunning: { false })
        let now = Date()
        size.tick(.init(wantsPlanSize: true, allowed: true, isScrolling: false), at: now)
        size.tick(.init(wantsPlanSize: true, allowed: true, isScrolling: false), at: now + 10)
        #expect(starts == 1)
        #expect(size.ended)
    }

    // MARK: One run for the bin, the path and the ad check

    /// An estimator that counts its calls and can be held.
    @MainActor private final class Estimator {
        var calls = 0
        var progress: LibraryEstimateProgress?
        private var held: CheckedContinuation<Void, Never>?
        var run = LibraryEstimateRun(estimate: LibraryEstimate(photos: 10, videos: 5, bytes: 3_000 * ICloudTier.bytesPerGB),
                                     failure: nil, milliseconds: 7)

        func estimate(_ progress: LibraryEstimateProgress) async -> LibraryEstimateRun {
            calls += 1
            self.progress = progress
            await withCheckedContinuation { held = $0 }
            return run
        }
        func release() { held?.resume(); held = nil }
    }

    @MainActor private final class Handed { var bytes: [Int64] = [] }

    private func store(_ estimator: Estimator, _ handed: Handed) -> NextPlanStore {
        let defaults = UserDefaults(suiteName: "EarlyPlanSizeTests.\(UUID().uuidString)")!
        return NextPlanStore(defaults: defaults, estimator: { await estimator.estimate($0) }, isFullAccess: { true },
                             onFinalEstimate: { handed.bytes.append($0) })
    }

    private func settle() async { try? await Task.sleep(for: .milliseconds(120)) }

    @Test("The early run has one worker and pauses until it may run; its answer is handed over once")
    func earlyRun() async {
        let estimator = Estimator(), handed = Handed()
        let store = store(estimator, handed)
        store.startEarlyEstimate()
        await settle()
        #expect(estimator.progress?.workers == 1)
        #expect(estimator.progress?.isPaused == true)
        store.setEarlyMayRun(true)
        #expect(estimator.progress?.isPaused == false)
        store.binClosed()
        #expect(estimator.progress?.isPaused == false, "a closed bin does not stop the early run")
        estimator.release()
        await settle()
        #expect(handed.bytes == [3_000 * ICloudTier.bytesPerGB])
        #expect(estimator.calls == 1)
        store.startEarlyEstimate()
        #expect(handed.bytes.count == 2, "fresh: handed over with no run")
        #expect(estimator.calls == 1)
    }

    @Test("A bin that opens, or a screen that waits, during an early run: one estimator call, the normal workers")
    func binAndPathTakeOver() async {
        let estimator = Estimator(), handed = Handed()
        let store = store(estimator, handed)
        store.startEarlyEstimate()
        await settle()
        store.startEstimate()      // the bin opens
        #expect(estimator.progress?.workers == nil)
        #expect(estimator.progress?.isPaused == false)
        store.binClosed()
        #expect(estimator.progress?.workers == 1, "back to the early rule")
        async let shared = store.sharedRun()
        await settle()
        #expect(estimator.progress?.workers == nil, "the path does not wait for a slow run")
        estimator.release()
        let run = await shared
        #expect(run?.estimate?.bytes == 3_000 * ICloudTier.bytesPerGB)
        #expect(run?.beganEarly == true, "savings.estimateMs is not written for it")
        #expect(estimator.calls == 1)
        #expect(handed.bytes.count == 1)
    }

    @Test("A bin run closed early is taken over by the early check, and is no early run for the time")
    func binRunTakenOver() async {
        let estimator = Estimator(), handed = Handed()
        let store = store(estimator, handed)
        store.startEstimate()
        await settle()
        store.binClosed()
        #expect(estimator.progress?.isPaused == true)
        store.startEarlyEstimate()
        store.setEarlyMayRun(true)
        #expect(estimator.progress?.isPaused == false)
        estimator.release()
        let run = await store.sharedRun()
        #expect(run?.beganEarly == false)
        #expect(estimator.calls == 1)
        #expect(handed.bytes.count == 1)
    }

    @Test("A cancelled run hands nothing over")
    func cancelled() async {
        let estimator = Estimator(), handed = Handed()
        estimator.run = LibraryEstimateRun(estimate: nil, failure: .cancelled, milliseconds: 0)
        let store = store(estimator, handed)
        store.startEarlyEstimate()
        await settle()
        estimator.release()
        await settle()
        #expect(handed.bytes.isEmpty)
        #expect(!store.isEstimating)
    }
}
