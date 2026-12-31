//
//  LibrarySizeEstimator.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import Photos
import os

/// The estimated library: exact counts, and a size in bytes made from a small sample.
struct LibraryEstimate: Equatable, Sendable {
    let photos: Int
    let videos: Int
    let bytes: Int64
}

/// A group of assets that share one mean size: all photos, or the videos of one duration stratum.
enum LibrarySampleGroup: Hashable, Sendable {
    case photos
    case videos(stratum: Int)
}

/// What the estimator needs from the photo library. The real one reads PhotoKit (`PhotoKitLibrarySource`). A test
/// passes a fake, so no test needs a photo library or real time.
///
/// Every call is synchronous and runs on the thread of the caller. The estimator calls them off the main actor.
protocol LibrarySizeSource: Sendable {
    /// The list of one group, sorted by creation date. The estimator asks once per group in each run, and uses the
    /// same list for the count and for the samples. The video strata cover every duration.
    func list(_ group: LibrarySampleGroup) -> any LibrarySampleList
}

/// The assets of one group, fetched once. The worker tasks of a run share it.
protocol LibrarySampleList: Sendable {
    /// The exact number of assets in the list.
    var count: Int { get }
    /// The size in bytes, summed over all resources, of the assets at `indexes`. An asset with no readable size gives
    /// nil. The result may be shorter than `indexes`.
    func sizes(at indexes: [Int]) -> [Int64?]
}

/// Why the estimator gave no number.
enum LibraryEstimateFailure: String, Sendable {
    /// Too few asset sizes could be read (the analytics word is `savings.estimate.fewSamples`).
    case fewSamples
    /// The task was cancelled before the estimate was ready.
    case cancelled
}

/// The answer of one estimator run, with the time it took (the analytics fact `savings.estimateMs`).
struct LibraryEstimateRun: Equatable, Sendable {
    let estimate: LibraryEstimate?
    let failure: LibraryEstimateFailure?
    let milliseconds: Int
}

/// What a run has read so far. The run writes it after each full round; a caller that needs the answer before the end
/// reads it. `onFirst` runs once, on the thread of the run, when the first answer is there.
final class LibraryEstimateProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var latest: LibraryEstimate?
    private let onFirst: (@Sendable (LibraryEstimate) -> Void)?

    init(onFirst: (@Sendable (LibraryEstimate) -> Void)? = nil) {
        self.onFirst = onFirst
    }

    var estimate: LibraryEstimate? { lock.withLock { latest } }

    func publish(_ estimate: LibraryEstimate) {
        let isFirst = lock.withLock {
            let first = latest == nil
            latest = estimate
            return first
        }
        if isFirst { onFirst?(estimate) }
    }
}

/// Estimates the library size WITHOUT walking the library (spec section 2.2).
///
/// - Counts are exact: `count` on a lazy fetch result does not enumerate the library.
/// - Photos: up to 400 assets, the middle of each of 400 even steps of the list sorted by creation date.
/// - Videos: four duration strata, the same way: up to 100, 200, 300 and 400 assets. The longest videos hold the most
///   bytes, so up to 400 of them every one is read.
/// - Each sampled asset counts the bytes of all its resources.
/// - The total is count times mean sample size, summed over the photos and the strata.
///
/// Each list is fetched once per run: photos, then the four video strata. The video count is the sum of the strata.
///
/// At most 1400 resource reads, spread over 4 parallel child tasks of one `.utility` task, in rounds. The first round
/// is an even plan of 72 reads (40 photos, 8 per stratum); 8 more even rounds read the rest. After each round the
/// estimate from everything read so far goes to `LibraryEstimateProgress`, so a caller never waits for the end. The
/// caller owns the time limit. The estimator checks for cancellation between fetches, rounds and reads.
enum LibrarySizeEstimator {
    /// The largest photo sample.
    nonisolated static let photoSampleCount = 400
    /// The largest sample of each video stratum, shortest first.
    nonisolated static let videoSampleCounts = [100, 200, 300, 400]
    /// The sample of the first round: photos, and each video stratum.
    nonisolated static let firstPhotoSamples = 40
    nonisolated static let firstVideoSamples = 8
    /// The rounds after the first one.
    nonisolated static let laterRounds = 8
    /// The number of parallel child tasks.
    nonisolated static let workerCount = 4
    /// A library with 20 photos or more needs at least this many photos with a readable size.
    nonisolated static let minPhotoSamples = 20

    /// The video duration strata in seconds: under 30, 30 to under 120, 120 to under 600, 600 and over.
    nonisolated static let strata: [(min: Double?, max: Double?)] = [
        (nil, 30), (30, 120), (120, 600), (600, nil),
    ]

    /// The estimate, or nil when it is not possible (too few samples, or cancelled). Use `run` to learn why and how
    /// long it took.
    nonisolated static func estimate() async -> LibraryEstimate? {
        await run().estimate
    }

    /// One estimator run. `source` is the photo library (a fake in tests). `workers` is the number of parallel child
    /// tasks. `progress` gets the estimate after each round.
    nonisolated static func run(using source: any LibrarySizeSource = PhotoKitLibrarySource(),
                                workers: Int = workerCount,
                                progress: LibraryEstimateProgress? = nil) async -> LibraryEstimateRun {
        let clock = ContinuousClock()
        let started = clock.now
        let task = Task.detached(priority: .utility) {
            await gather(from: source, workers: workers, progress: progress)
        }
        let gathered = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        let elapsed = started.duration(to: clock.now).components
        let milliseconds = Int(elapsed.seconds) * 1000 + Int(elapsed.attoseconds / 1_000_000_000_000_000)
        #if DEBUG
        DiagnosticsLog.shared.log("OnboardingTiming", "estimate_run_ms_\(milliseconds)_cancelled_\(gathered == nil || Task.isCancelled)")
        #endif
        guard let gathered, !Task.isCancelled else {
            return LibraryEstimateRun(estimate: nil, failure: .cancelled, milliseconds: milliseconds)
        }
        let total = combine(gathered)
        guard let total else {
            #if DEBUG
            log.info("estimate: too few samples, photos \(gathered.photos), videos \(gathered.videos), \(milliseconds) ms")
            #endif
            return LibraryEstimateRun(estimate: nil, failure: .fewSamples, milliseconds: milliseconds)
        }
        #if DEBUG
        log.info("estimate: photos \(gathered.photos), videos \(gathered.videos), bytes \(total), reads \(gathered.reads), \(milliseconds) ms")
        #endif
        let estimate = LibraryEstimate(photos: gathered.photos, videos: gathered.videos, bytes: total)
        return LibraryEstimateRun(estimate: estimate, failure: nil, milliseconds: milliseconds)
    }

    /// The pure part: count times mean sample size, summed over the photos and the video strata.
    /// - Samples of 0 bytes or less (no size) are dropped.
    /// - A strata entry with count 0 is ignored.
    /// - Returns nil when a library of 20 photos or more has fewer than 20 good photo samples, when a library of
    ///   1 to 19 photos has no good photo sample, or when a stratum with assets has no good sample.
    nonisolated static func combine(photoCount: Int, photoSamples: [Int64],
                                    strata: [(count: Int, samples: [Int64])]) -> Int64? {
        var total = 0.0
        if photoCount > 0 {
            let good = photoSamples.filter { $0 > 0 }
            let needed = photoCount >= minPhotoSamples ? minPhotoSamples : 1
            guard good.count >= needed else { return nil }
            total += Double(photoCount) * mean(good)
        }
        for stratum in strata where stratum.count > 0 {
            let good = stratum.samples.filter { $0 > 0 }
            guard !good.isEmpty else { return nil }
            total += Double(stratum.count) * mean(good)
        }
        guard total.isFinite, total >= 0, total < 9e18 else { return nil }
        return Int64(total.rounded())
    }

    /// `samples` indexes spread evenly over `count` assets, each in the middle of its step:
    /// `(2 * i + 1) * count / (2 * samples)`. This is random access on a lazy fetch result, not a walk. When the list
    /// is no longer than `samples`, every index.
    nonisolated static func evenIndexes(count: Int, samples: Int) -> [Int] {
        guard count > 0, samples > 0 else { return [] }
        if count <= samples { return Array(0..<count) }
        return (0..<samples).map { (2 * $0 + 1) * count / (2 * samples) }
    }

    /// The reads to make: the photo indexes, then the indexes of each stratum that has assets.
    nonisolated static func samplePlan(photoCount: Int, stratumCounts: [Int]) -> [(group: LibrarySampleGroup, indexes: [Int])] {
        var plan: [(group: LibrarySampleGroup, indexes: [Int])] = []
        let photoIndexes = evenIndexes(count: photoCount, samples: photoSampleCount)
        if !photoIndexes.isEmpty { plan.append((.photos, photoIndexes)) }
        for (stratum, count) in stratumCounts.enumerated() where videoSampleCounts.indices.contains(stratum) {
            let indexes = evenIndexes(count: count, samples: videoSampleCounts[stratum])
            if !indexes.isEmpty { plan.append((.videos(stratum: stratum), indexes)) }
        }
        return plan
    }

    /// Cuts a plan into rounds. The first round holds, per group, an even pick of 40 (photos) or 8 (videos) of the
    /// group's indexes. The rest goes to 8 more rounds, every eighth index in turn, so each round covers the whole
    /// time line. Each index is in exactly one round.
    nonisolated static func rounds(_ plan: [(group: LibrarySampleGroup, indexes: [Int])])
        -> [[(group: LibrarySampleGroup, indexes: [Int])]] {
        var rounds: [[(group: LibrarySampleGroup, indexes: [Int])]] = Array(repeating: [], count: 1 + laterRounds)
        for item in plan {
            let first = item.group == .photos ? firstPhotoSamples : firstVideoSamples
            let picked = Set(evenIndexes(count: item.indexes.count, samples: first))
            var parts: [[Int]] = Array(repeating: [], count: 1 + laterRounds)
            var rest = 0
            for (position, index) in item.indexes.enumerated() {
                if picked.contains(position) {
                    parts[0].append(index)
                } else {
                    parts[1 + rest % laterRounds].append(index)
                    rest += 1
                }
            }
            for (round, indexes) in parts.enumerated() where !indexes.isEmpty {
                rounds[round].append((item.group, indexes))
            }
        }
        return rounds.filter { !$0.isEmpty }
    }

    /// Deals the single reads of a plan to `workers` buckets, one at a time in turn, so each worker gets about the
    /// same number of reads. Inside a bucket the reads are grouped by group, indexes ascending.
    nonisolated static func distribute(_ plan: [(group: LibrarySampleGroup, indexes: [Int])],
                                       workers: Int) -> [[(group: LibrarySampleGroup, indexes: [Int])]] {
        let buckets = max(workers, 1)
        var reads: [[(group: LibrarySampleGroup, index: Int)]] = Array(repeating: [], count: buckets)
        var turn = 0
        for item in plan {
            for index in item.indexes {
                reads[turn % buckets].append((item.group, index))
                turn += 1
            }
        }
        return reads.map { bucket in
            var order: [LibrarySampleGroup] = []
            var byGroup: [LibrarySampleGroup: [Int]] = [:]
            for read in bucket {
                if byGroup[read.group] == nil { order.append(read.group) }
                byGroup[read.group, default: []].append(read.index)
            }
            return order.map { (group: $0, indexes: byGroup[$0] ?? []) }
        }
    }

    // MARK: Internals

    private nonisolated static func mean(_ values: [Int64]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sum = values.reduce(0.0) { $0 + Double($1) }
        return sum / Double(values.count)
    }

    private struct Stratum: Sendable {
        let count: Int
        var samples: [Int64]
    }

    private struct Gathered: Sendable {
        let photos: Int
        let videos: Int
        var photoSamples: [Int64]
        var strata: [Stratum]
        var reads: Int
    }

    private struct GroupSizes: Sendable {
        let group: LibrarySampleGroup
        let sizes: [Int64?]
        let milliseconds: Int
    }

    private nonisolated static func combine(_ gathered: Gathered) -> Int64? {
        combine(photoCount: gathered.photos, photoSamples: gathered.photoSamples,
                strata: gathered.strata.map { (count: $0.count, samples: $0.samples) })
    }

    /// One fetch per list, then the sampled reads, round by round, on `workers` parallel child tasks. Nil when
    /// cancelled.
    private nonisolated static func gather(from source: any LibrarySizeSource, workers: Int,
                                           progress: LibraryEstimateProgress?) async -> Gathered? {
        let clock = ContinuousClock()
        let groups = [LibrarySampleGroup.photos] + strata.indices.map { LibrarySampleGroup.videos(stratum: $0) }
        var lists: [LibrarySampleGroup: any LibrarySampleList] = [:]
        var listCounts: [LibrarySampleGroup: Int] = [:]
        for group in groups {
            if Task.isCancelled { return nil }
            let started = clock.now
            let list = source.list(group)
            lists[group] = list
            listCounts[group] = list.count
            #if DEBUG
            DiagnosticsLog.shared.log("OnboardingTiming", "estimate_fetch_\(name(group))_ms_\(milliseconds(since: started))")
            #endif
        }
        let photos = listCounts[.photos] ?? 0
        let counts = strata.indices.map { listCounts[.videos(stratum: $0)] ?? 0 }
        let videos = counts.reduce(0, +)

        let shared = lists
        var gathered = Gathered(photos: photos, videos: videos, photoSamples: [],
                                strata: counts.map { Stratum(count: $0, samples: []) }, reads: 0)
        #if DEBUG
        var groupMilliseconds: [LibrarySampleGroup: Int] = [:]
        #endif
        for round in rounds(samplePlan(photoCount: photos, stratumCounts: counts)) {
            if Task.isCancelled { return nil }
            let results = await read(distribute(round, workers: workers), from: shared)
            if Task.isCancelled { return nil }
            for result in results {
                gathered.reads += result.sizes.count
                let good = result.sizes.compactMap { $0 }
                switch result.group {
                case .photos:
                    gathered.photoSamples += good
                case .videos(let stratum):
                    if gathered.strata.indices.contains(stratum) { gathered.strata[stratum].samples += good }
                }
                #if DEBUG
                groupMilliseconds[result.group, default: 0] += result.milliseconds
                #endif
            }
            // Only full rounds count: half a round would lean to the older items.
            if let progress, let total = combine(gathered) {
                progress.publish(LibraryEstimate(photos: photos, videos: videos, bytes: total))
            }
        }
        #if DEBUG
        // Summed over the workers that read the group, so the groups overlap in time.
        for group in groups {
            guard let sum = groupMilliseconds[group] else { continue }
            DiagnosticsLog.shared.log("OnboardingTiming", "estimate_reads_\(name(group))_sum_ms_\(sum)")
        }
        #endif
        return gathered
    }

    /// The reads of one round: one child task per bucket.
    private nonisolated static func read(_ buckets: [[(group: LibrarySampleGroup, indexes: [Int])]],
                                         from lists: [LibrarySampleGroup: any LibrarySampleList]) async -> [GroupSizes] {
        await withTaskGroup(of: [GroupSizes].self) { group -> [GroupSizes] in
            for bucket in buckets where !bucket.isEmpty {
                group.addTask {
                    var out: [GroupSizes] = []
                    for item in bucket {
                        if Task.isCancelled { break }
                        guard let list = lists[item.group] else { continue }
                        let started = ContinuousClock().now
                        let sizes = list.sizes(at: item.indexes)
                        out.append(GroupSizes(group: item.group, sizes: sizes, milliseconds: milliseconds(since: started)))
                    }
                    return out
                }
            }
            var all: [GroupSizes] = []
            for await part in group { all += part }
            return all
        }
    }

    private nonisolated static func milliseconds(since started: ContinuousClock.Instant) -> Int {
        let elapsed = started.duration(to: ContinuousClock().now).components
        return Int(elapsed.seconds) * 1000 + Int(elapsed.attoseconds / 1_000_000_000_000_000)
    }

    #if DEBUG
    private nonisolated static func name(_ group: LibrarySampleGroup) -> String {
        switch group {
        case .photos: return "photos"
        case .videos(let stratum): return "videos\(stratum)"
        }
    }

    private nonisolated static let log = Logger(subsystem: "com.cloudfull.app", category: "LibrarySizeEstimator")
    #endif
}

/// The real photo library, read through PhotoKit. Each list is one lazy fetch: `count` does not walk the library, and
/// a sample uses `objects(at:)`, which is random access.
struct PhotoKitLibrarySource: LibrarySizeSource {
    func list(_ group: LibrarySampleGroup) -> any LibrarySampleList {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        switch group {
        case .photos:
            return PhotoKitSampleList(PHAsset.fetchAssets(with: .image, options: options))
        case .videos(let stratum):
            if LibrarySizeEstimator.strata.indices.contains(stratum) {
                let bounds = LibrarySizeEstimator.strata[stratum]
                switch (bounds.min, bounds.max) {
                case (nil, let upper?):
                    options.predicate = NSPredicate(format: "duration < %f", upper)
                case (let lower?, let upper?):
                    options.predicate = NSPredicate(format: "duration >= %f AND duration < %f", lower, upper)
                case (let lower?, nil):
                    options.predicate = NSPredicate(format: "duration >= %f", lower)
                case (nil, nil):
                    break
                }
            }
            return PhotoKitSampleList(PHAsset.fetchAssets(with: .video, options: options))
        }
    }
}

/// One fetch result, shared by the worker tasks. `@unchecked Sendable`: the lock guards every use of the
/// `PHFetchResult` after `init`. The `PHAsset`s of a sample are used only by the task that took them.
private final class PhotoKitSampleList: LibrarySampleList, @unchecked Sendable {
    let count: Int
    private let result: PHFetchResult<PHAsset>
    private let lock = NSLock()

    init(_ result: PHFetchResult<PHAsset>) {
        self.result = result
        count = result.count
    }

    func sizes(at indexes: [Int]) -> [Int64?] {
        let valid = indexes.filter { $0 >= 0 && $0 < count }
        guard !valid.isEmpty else { return [] }
        let assets = lock.withLock { result.objects(at: IndexSet(valid)) }
        var sizes: [Int64?] = []
        for asset in assets {
            if Task.isCancelled { break }
            sizes.append(PhotoLibraryService.allResourcesBytes(for: asset))
        }
        return sizes
    }
}
