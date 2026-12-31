//
//  LibrarySizeEstimatorTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// A photo library that is a few numbers, so no test needs PhotoKit or real time. Every size is a function of the
/// group and the index. It records each fetch and each read.
private final class FakeLibrarySource: LibrarySizeSource, @unchecked Sendable {
    let photos: Int
    let stratumCounts: [Int]
    let sizeOf: @Sendable (LibrarySampleGroup, Int) -> Int64?
    let delay: TimeInterval
    private let lock = NSLock()
    private var reads: [(LibrarySampleGroup, Int)] = []
    private var fetched: [LibrarySampleGroup] = []

    init(photos: Int, stratumCounts: [Int] = [0, 0, 0, 0], delay: TimeInterval = 0,
         sizeOf: @escaping @Sendable (LibrarySampleGroup, Int) -> Int64?) {
        self.photos = photos
        self.stratumCounts = stratumCounts
        self.sizeOf = sizeOf
        self.delay = delay
    }

    private struct List: LibrarySampleList {
        let count: Int
        let read: @Sendable ([Int]) -> [Int64?]
        func sizes(at indexes: [Int]) -> [Int64?] { read(indexes) }
    }

    func list(_ group: LibrarySampleGroup) -> any LibrarySampleList {
        lock.lock(); fetched.append(group); lock.unlock()
        let count: Int
        switch group {
        case .photos: count = photos
        case .videos(let stratum): count = stratumCounts[stratum]
        }
        return List(count: count) { self.sizes(group: group, indexes: $0) }
    }

    private func sizes(group: LibrarySampleGroup, indexes: [Int]) -> [Int64?] {
        if delay > 0 { Thread.sleep(forTimeInterval: delay) }
        lock.lock()
        for index in indexes { reads.append((group, index)) }
        lock.unlock()
        return indexes.map { sizeOf(group, $0) }
    }

    var fetches: [LibrarySampleGroup] {
        lock.lock(); defer { lock.unlock() }
        return fetched
    }

    var readCount: Int {
        lock.lock(); defer { lock.unlock() }
        return reads.count
    }

    var distinctReadCount: Int {
        lock.lock(); defer { lock.unlock() }
        return Set(reads.map { "\($0.0)-\($0.1)" }).count
    }
}

@Suite("LibrarySizeEstimator")
struct LibrarySizeEstimatorTests {
    private typealias Stratum = (count: Int, samples: [Int64])

    // MARK: combine (pure)

    @Test("combine: photo count times the mean photo sample")
    func photoMean() {
        let samples = [Int64](repeating: 3_000_000, count: 30) + [Int64](repeating: 5_000_000, count: 10)
        // Mean = (30 x 3 + 10 x 5) / 40 = 3.5 MB.
        let total = LibrarySizeEstimator.combine(photoCount: 1_000, photoSamples: samples, strata: [])
        #expect(total == 3_500_000_000)
    }

    @Test("combine: adds each stratum as count times its mean")
    func strataMean() {
        let strata: [Stratum] = [
            (count: 100, samples: [10_000_000, 30_000_000]),    // mean 20 MB
            (count: 10, samples: [200_000_000]),                // mean 200 MB
        ]
        let photos = [Int64](repeating: 2_000_000, count: 40)
        let total = LibrarySizeEstimator.combine(photoCount: 500, photoSamples: photos, strata: strata)
        // 500 x 2 MB + 100 x 20 MB + 10 x 200 MB = 1000 + 2000 + 2000 MB.
        #expect(total == 5_000_000_000)
    }

    @Test("combine: samples with no size (0 or less) are dropped, not counted as zero")
    func dropsEmptySamples() {
        let samples = [Int64](repeating: 4_000_000, count: 25) + [Int64](repeating: 0, count: 15)
        #expect(LibrarySizeEstimator.combine(photoCount: 100, photoSamples: samples, strata: []) == 400_000_000)
        let withNegative = samples + [-1]
        #expect(LibrarySizeEstimator.combine(photoCount: 100, photoSamples: withNegative, strata: []) == 400_000_000)
    }

    @Test("combine: fewer than 20 good photo samples gives nil for a library of 20 photos or more")
    func fewPhotoSamples() {
        let nineteen = [Int64](repeating: 4_000_000, count: 19)
        #expect(LibrarySizeEstimator.combine(photoCount: 1_000, photoSamples: nineteen, strata: []) == nil)
        let twenty = [Int64](repeating: 4_000_000, count: 20)
        #expect(LibrarySizeEstimator.combine(photoCount: 1_000, photoSamples: twenty, strata: []) == 4_000_000_000)
        // 19 good plus 21 empty is still 19 good.
        let mixed = nineteen + [Int64](repeating: 0, count: 21)
        #expect(LibrarySizeEstimator.combine(photoCount: 1_000, photoSamples: mixed, strata: []) == nil)
        #expect(LibrarySizeEstimator.combine(photoCount: 20, photoSamples: nineteen, strata: []) == nil)
    }

    @Test("combine: a small library needs only one good photo sample")
    func smallLibrary() {
        #expect(LibrarySizeEstimator.combine(photoCount: 5, photoSamples: [2_000_000], strata: []) == 10_000_000)
        #expect(LibrarySizeEstimator.combine(photoCount: 5, photoSamples: [], strata: []) == nil)
    }

    @Test("combine: no photos means no photo samples are needed")
    func noPhotos() {
        let strata: [Stratum] = [(count: 4, samples: [50_000_000])]
        #expect(LibrarySizeEstimator.combine(photoCount: 0, photoSamples: [], strata: strata) == 200_000_000)
        #expect(LibrarySizeEstimator.combine(photoCount: 0, photoSamples: [], strata: []) == 0)
    }

    @Test("combine: a stratum with assets and no good sample gives nil")
    func emptyStratum() {
        let photos = [Int64](repeating: 2_000_000, count: 40)
        let strata: [Stratum] = [(count: 100, samples: [10_000_000]), (count: 5, samples: [])]
        #expect(LibrarySizeEstimator.combine(photoCount: 500, photoSamples: photos, strata: strata) == nil)
        let allEmpty: [Stratum] = [(count: 5, samples: [0, 0, 0])]
        #expect(LibrarySizeEstimator.combine(photoCount: 500, photoSamples: photos, strata: allEmpty) == nil)
    }

    @Test("combine: a stratum with count 0 is ignored, even with no samples")
    func zeroCountStratum() {
        let photos = [Int64](repeating: 2_000_000, count: 40)
        let strata: [Stratum] = [(count: 0, samples: []), (count: 10, samples: [30_000_000]), (count: 0, samples: [99_000_000])]
        let total = LibrarySizeEstimator.combine(photoCount: 500, photoSamples: photos, strata: strata)
        let expected: Int64 = 1_300_000_000
        #expect(total == expected)
    }

    // MARK: Sample plan

    @Test("evenIndexes: the middle of each step, in range, ascending and distinct")
    func evenIndexes() {
        #expect(LibrarySizeEstimator.evenIndexes(count: 400, samples: 40) == (0..<40).map { $0 * 10 + 5 })
        #expect(LibrarySizeEstimator.evenIndexes(count: 1_000, samples: 8) == [62, 187, 312, 437, 562, 687, 812, 937])
        #expect(LibrarySizeEstimator.evenIndexes(count: 41, samples: 40).count == 40)
        let many = LibrarySizeEstimator.evenIndexes(count: 123_457, samples: 40)
        #expect(many.count == 40)
        #expect(many.first == 123_457 / 80)
        #expect(many.allSatisfy { $0 >= 0 && $0 < 123_457 })
        #expect(many == many.sorted())
        #expect(Set(many).count == 40)
    }

    @Test("evenIndexes: a short list is read whole; an empty one gives nothing")
    func evenIndexesShort() {
        #expect(LibrarySizeEstimator.evenIndexes(count: 3, samples: 40) == [0, 1, 2])
        #expect(LibrarySizeEstimator.evenIndexes(count: 40, samples: 40).count == 40)
        #expect(LibrarySizeEstimator.evenIndexes(count: 0, samples: 40).isEmpty)
        #expect(LibrarySizeEstimator.evenIndexes(count: -4, samples: 40).isEmpty)
        #expect(LibrarySizeEstimator.evenIndexes(count: 10, samples: 0).isEmpty)
    }

    /// A plan of 1,400 reads, for the parts that only move reads about.
    private var bigPlan: [(group: LibrarySampleGroup, indexes: [Int])] {
        zip(LibrarySizeEstimator.groups, [400, 100, 200, 300, 400]).map { (group: $0, indexes: Array(0..<$1)) }
    }

    @Test("firstRound: an even plan of 72; a group with no assets adds no reads")
    func firstRound() {
        let first = LibrarySizeEstimator.firstRound(counts: [44_801, 1_000, 2_000, 3_000, 900])
        #expect(first.map { $0.group } == LibrarySizeEstimator.groups)
        #expect(first.map { $0.indexes.count } == [40, 8, 8, 8, 8])
        let one = LibrarySizeEstimator.firstRound(counts: [0, 0, 5, 0, 0])
        #expect(one.count == 1)
        #expect(one[0].group == .videos(stratum: 1))
        #expect(one[0].indexes == [0, 1, 2, 3, 4])
        #expect(LibrarySizeEstimator.firstRound(counts: [0, 0, 0, 0, 0]).isEmpty)
    }

    @Test("allocation: 1,400 reads follow count times mean size, so a group with more bytes gets more")
    func allocationFollowsBytes() {
        let counts = [50_000, 3_000, 1_000, 300, 500]
        let reads = LibrarySizeEstimator.allocation(counts: counts, means: [2e6, 2e7, 8e7, 4e8, 1e9])
        #expect(reads.reduce(0, +) == 1_400)
        // Bytes: 100, 60, 80, 120 and 500 GB.
        #expect(reads[4] > reads[3] && reads[3] >= reads[0] && reads[0] >= reads[2] && reads[2] >= reads[1])
        #expect(reads.allSatisfy { $0 >= 120 })
        for (read, count) in zip(reads, counts) { #expect(read <= count) }
    }

    @Test("allocation: many short videos get more reads than a few long ones of the same size each")
    func allocationShortVideos() {
        let reads = LibrarySizeEstimator.allocation(counts: [0, 9_000, 3_000, 0, 0], means: [0, 3e7, 3e7, 0, 0])
        #expect(reads.reduce(0, +) == 1_400)
        #expect(reads[1] > 2 * reads[2])
    }

    @Test("allocation: a small group is read whole and its share goes to the others")
    func allocationSmallGroups() {
        let reads = LibrarySizeEstimator.allocation(counts: [50_000, 30, 0, 0, 3], means: [2e6, 2e7, 0, 0, 1e12])
        #expect(reads == [1_367, 30, 0, 0, 3])
        #expect(LibrarySizeEstimator.allocation(counts: [10, 20, 0, 0, 0], means: [1, 1, 0, 0, 0]) == [10, 20, 0, 0, 0])
        // A group with no readable size keeps the floor.
        #expect(LibrarySizeEstimator.allocation(counts: [50_000, 5_000, 0, 0, 0], means: [2e6, 0, 0, 0, 0]) == [1_280, 120, 0, 0, 0])
    }

    @Test("restPlan and rounds: with the first round, no read twice, at most 1,400, in 8 even rounds")
    func restPlanAndRounds() {
        let counts = [44_801, 1_000, 2_000, 3_000, 90]
        let reads = LibrarySizeEstimator.allocation(counts: counts, means: [3e6, 2e7, 7e7, 3e8, 1e9])
        let rest = LibrarySizeEstimator.restPlan(counts: counts, reads: reads)
        let rounds = LibrarySizeEstimator.rounds(rest)
        #expect(rounds.count == 8)
        var seen = Set<String>()
        var total = 0
        for round in [LibrarySizeEstimator.firstRound(counts: counts)] + rounds {
            for item in round {
                total += item.indexes.count
                for index in item.indexes { seen.insert("\(item.group)-\(index)") }
            }
        }
        #expect(seen.count == total, "none twice")
        #expect(total <= 1_400 && total >= 1_370)
        #expect(seen.filter { $0.hasPrefix("videos(stratum: 3)") }.count == 90, "the small group is read whole")
    }

    @Test("distribute: every read goes to exactly one worker, and the workers carry about the same load")
    func distribute() {
        let buckets = LibrarySizeEstimator.distribute(bigPlan, workers: 4)
        #expect(buckets.count == 4)
        let loads = buckets.map { $0.map { $0.indexes.count }.reduce(0, +) }
        #expect(loads.reduce(0, +) == 1_400)
        #expect(loads.allSatisfy { $0 == 350 })
        var seen = Set<String>()
        for bucket in buckets {
            for item in bucket {
                for index in item.indexes { seen.insert("\(item.group)-\(index)") }
            }
        }
        #expect(seen.count == 1_400)
        // Indexes inside a group are ascending.
        for bucket in buckets {
            for item in bucket { #expect(item.indexes == item.indexes.sorted()) }
        }
    }

    @Test("distribute: zero or one worker gives one bucket with every read")
    func distributeOneWorker() {
        let plan = LibrarySizeEstimator.firstRound(counts: [100, 3, 0, 0, 0])
        for workers in [0, 1] {
            let buckets = LibrarySizeEstimator.distribute(plan, workers: workers)
            #expect(buckets.count == 1)
            #expect(buckets[0].map { $0.indexes.count }.reduce(0, +) == 43)
        }
    }

    @Test("run: a paused run reads nothing more, goes on when resumed, and does not count the pause as its time")
    func runPauses() async {
        let source = FakeLibrarySource(photos: 900_000, stratumCounts: [20_000, 30_000, 5_000, 800]) { _, _ in 3_000_000 }
        final class Box: @unchecked Sendable { var progress: LibraryEstimateProgress? }
        let box = Box()
        let progress = LibraryEstimateProgress { _ in box.progress?.isPaused = true }
        box.progress = progress
        let task = Task { await LibrarySizeEstimator.run(using: source, progress: progress) }
        try? await Task.sleep(for: .milliseconds(1_500))
        #expect(source.readCount == 72)
        progress.isPaused = false
        let run = await task.value
        #expect(source.readCount > 1_300)
        #expect(run.estimate != nil)
        #expect(run.milliseconds < 1_200)
        box.progress = nil
    }

    @Test("run: a run that stays paused past its limit ends as cancelled, and reads nothing more")
    func longPauseEndsTheRun() async {
        #expect(LibraryEstimateProgress().pauseLimit == .seconds(600))
        let source = FakeLibrarySource(photos: 900_000, stratumCounts: [20_000, 30_000, 5_000, 800]) { _, _ in 3_000_000 }
        final class Box: @unchecked Sendable { var progress: LibraryEstimateProgress? }
        let box = Box()
        let progress = LibraryEstimateProgress(pauseLimit: .milliseconds(200)) { _ in box.progress?.isPaused = true }
        box.progress = progress
        let run = await LibrarySizeEstimator.run(using: source, progress: progress)
        #expect(run.failure == .cancelled)
        #expect(run.estimate == nil)
        #expect(source.readCount == 72)
        box.progress = nil
    }

    // MARK: run (with a fake library)

    @Test("run: the estimate matches the combine of the same samples, with exact counts")
    func runEstimate() async {
        // Every photo is 4 MB. Every video is 100 MB in stratum 0 and 800 MB in stratum 2.
        let source = FakeLibrarySource(photos: 2_000, stratumCounts: [50, 0, 10, 0]) { group, _ in
            switch group {
            case .photos: return 4_000_000
            case .videos(let stratum): return stratum == 0 ? 100_000_000 : 800_000_000
            }
        }
        let run = await LibrarySizeEstimator.run(using: source)
        #expect(run.failure == nil)
        #expect(run.estimate == LibraryEstimate(photos: 2_000, videos: 60, bytes: 8_000_000_000 + 5_000_000_000 + 8_000_000_000))
        #expect(run.milliseconds >= 0)
        #expect(source.readCount <= 1_400 && source.readCount >= 1_300, "the small groups whole, the rest photos")
        #expect(source.distinctReadCount == source.readCount)
    }

    @Test("run: at most 1400 reads, none twice, whatever the library size")
    func runReadBudget() async {
        let source = FakeLibrarySource(photos: 900_000, stratumCounts: [20_000, 30_000, 5_000, 800]) { _, _ in 3_000_000 }
        let run = await LibrarySizeEstimator.run(using: source)
        #expect(run.estimate != nil)
        #expect(source.readCount <= 1_400 && source.readCount >= 1_370)
        #expect(source.distinctReadCount == source.readCount)
    }

    @Test("run: the first answer is there after 72 reads, long before the end")
    func runEarlyAnswer() async {
        let source = FakeLibrarySource(photos: 900_000, stratumCounts: [20_000, 30_000, 5_000, 800]) { _, _ in 3_000_000 }
        final class Box: @unchecked Sendable { var readsAtFirst = 0; var first: LibraryEstimate? }
        let box = Box()
        let progress = LibraryEstimateProgress { estimate in
            box.readsAtFirst = source.readCount
            box.first = estimate
        }
        let run = await LibrarySizeEstimator.run(using: source, progress: progress)
        #expect(box.readsAtFirst == 72)
        #expect(box.first == run.estimate, "every size is the same, so the first answer is the final one")
        #expect(progress.estimate == run.estimate)
    }

    @Test("run: one worker gives the same answer as four")
    func runWorkersAgree() async {
        let make = {
            FakeLibrarySource(photos: 3_000, stratumCounts: [100, 40, 7, 1]) { group, index in
                Int64(1_000_000 + index * 1_000) + (group == .photos ? 0 : 50_000_000)
            }
        }
        let one = await LibrarySizeEstimator.run(using: make(), workers: 1)
        let four = await LibrarySizeEstimator.run(using: make(), workers: 4)
        #expect(one.estimate != nil)
        #expect(one.estimate == four.estimate)
    }

    @Test("run: sizes that cannot be read give fewSamples and no estimate")
    func runFewSamples() async {
        let source = FakeLibrarySource(photos: 2_000, stratumCounts: [0, 0, 0, 0]) { _, index in
            index < 10 ? 4_000_000 : nil      // only the first photos have a size: fewer than 20 of the sample
        }
        let run = await LibrarySizeEstimator.run(using: source)
        #expect(run.estimate == nil)
        #expect(run.failure == .fewSamples)
    }

    @Test("run: a video stratum with no readable size gives fewSamples")
    func runStratumUnreadable() async {
        let source = FakeLibrarySource(photos: 2_000, stratumCounts: [10, 0, 0, 0]) { group, _ in
            group == .photos ? 4_000_000 : nil
        }
        let run = await LibrarySizeEstimator.run(using: source)
        #expect(run.estimate == nil)
        #expect(run.failure == .fewSamples)
    }

    @Test("run: an empty library gives a zero estimate, not a failure")
    func runEmpty() async {
        let source = FakeLibrarySource(photos: 0, stratumCounts: [0, 0, 0, 0]) { _, _ in nil }
        let run = await LibrarySizeEstimator.run(using: source)
        #expect(run.estimate == LibraryEstimate(photos: 0, videos: 0, bytes: 0))
        #expect(run.failure == nil)
        #expect(source.readCount == 0)
    }

    @Test("run: each list is fetched once, and gives both the count and the samples")
    func runOneFetchPerList() async {
        let source = FakeLibrarySource(photos: 2_000, stratumCounts: [50, 20, 10, 3]) { _, _ in 1_000_000 }
        let run = await LibrarySizeEstimator.run(using: source)
        #expect(source.fetches == [.photos, .videos(stratum: 0), .videos(stratum: 1), .videos(stratum: 2), .videos(stratum: 3)])
        #expect(run.estimate?.videos == 83, "the video count is the sum of the strata")
        #expect(source.readCount <= 1_400 && source.readCount >= 1_300)
        #expect(source.distinctReadCount == source.readCount)
    }

    @Test("run: the time shows in milliseconds, and a slow source is reported as slow")
    func runTiming() async {
        let source = FakeLibrarySource(photos: 100, stratumCounts: [0, 0, 0, 0], delay: 0.05) { _, _ in 1_000_000 }
        let run = await LibrarySizeEstimator.run(using: source, workers: 1)
        #expect(run.estimate != nil)
        #expect(run.milliseconds >= 40)
    }

    @Test("run: a cancelled run gives no estimate")
    func runCancelled() async {
        // The source is slow, so the task is still gathering when it is cancelled.
        let source = FakeLibrarySource(photos: 100_000, stratumCounts: [10, 10, 10, 10], delay: 0.2) { _, _ in 1_000_000 }
        let task = Task { await LibrarySizeEstimator.run(using: source, workers: 4) }
        try? await Task.sleep(for: .milliseconds(50))
        task.cancel()
        let run = await task.value
        #expect(run.estimate == nil)
        #expect(run.failure == .cancelled)
    }

    @Test("The video strata are 30 s, 120 s and 600 s")
    func strata() {
        let bounds = LibrarySizeEstimator.strata
        #expect(bounds.count == 4)
        #expect(bounds[0].min == nil && bounds[0].max == 30)
        #expect(bounds[1].min == 30 && bounds[1].max == 120)
        #expect(bounds[2].min == 120 && bounds[2].max == 600)
        #expect(bounds[3].min == 600 && bounds[3].max == nil)
    }
}
