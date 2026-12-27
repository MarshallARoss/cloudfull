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
    /// The exact number of photos.
    func photoCount() -> Int
    /// The exact number of videos.
    func videoCount() -> Int
    /// The exact video count of each stratum in `LibrarySizeEstimator.strata`, in the same order.
    func videoStratumCounts() -> [Int]
    /// The size in bytes, summed over all resources, of the assets at `indexes` of the group's list (sorted by
    /// creation date). An asset with no readable size gives nil. The result may be shorter than `indexes`.
    func sampleSizes(group: LibrarySampleGroup, indexes: [Int]) -> [Int64?]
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

/// Estimates the library size WITHOUT walking the library (spec section 2.2).
///
/// - Counts are exact: `count` on a lazy fetch result does not enumerate the library.
/// - Photos: 40 assets at evenly spaced indexes of the list sorted by creation date.
/// - Videos: four duration strata, 8 evenly spaced assets from each stratum that has assets.
/// - Each sampled asset counts the bytes of all its resources.
/// - The total is count times mean sample size, summed over the photos and the strata.
///
/// At most 72 resource reads, spread over 4 parallel child tasks of one `.utility` task. The caller owns the time
/// limit: onboarding drops a late answer and skips the screen. The estimator checks for cancellation between reads.
enum LibrarySizeEstimator {
    /// The photo sample size.
    nonisolated static let photoSampleCount = 40
    /// The sample size of each video stratum.
    nonisolated static let videoSamplesPerStratum = 8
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
    /// tasks.
    nonisolated static func run(using source: any LibrarySizeSource = PhotoKitLibrarySource(),
                                workers: Int = workerCount) async -> LibraryEstimateRun {
        let clock = ContinuousClock()
        let started = clock.now
        let task = Task.detached(priority: .utility) {
            await gather(from: source, workers: workers)
        }
        let gathered = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        let elapsed = started.duration(to: clock.now).components
        let milliseconds = Int(elapsed.seconds) * 1000 + Int(elapsed.attoseconds / 1_000_000_000_000_000)
        guard let gathered, !Task.isCancelled else {
            return LibraryEstimateRun(estimate: nil, failure: .cancelled, milliseconds: milliseconds)
        }
        let total = combine(photoCount: gathered.photos, photoSamples: gathered.photoSamples,
                            strata: gathered.strata.map { (count: $0.count, samples: $0.samples) })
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

    /// `samples` indexes spread evenly over `count` assets: `i * count / samples`. This is random access on a lazy
    /// fetch result, not a walk. When the list is no longer than `samples`, every index.
    nonisolated static func evenIndexes(count: Int, samples: Int) -> [Int] {
        guard count > 0, samples > 0 else { return [] }
        if count <= samples { return Array(0..<count) }
        return (0..<samples).map { $0 * count / samples }
    }

    /// The reads to make: the photo indexes, then the indexes of each stratum that has assets.
    nonisolated static func samplePlan(photoCount: Int, stratumCounts: [Int]) -> [(group: LibrarySampleGroup, indexes: [Int])] {
        var plan: [(group: LibrarySampleGroup, indexes: [Int])] = []
        let photoIndexes = evenIndexes(count: photoCount, samples: photoSampleCount)
        if !photoIndexes.isEmpty { plan.append((.photos, photoIndexes)) }
        for (stratum, count) in stratumCounts.enumerated() {
            let indexes = evenIndexes(count: count, samples: videoSamplesPerStratum)
            if !indexes.isEmpty { plan.append((.videos(stratum: stratum), indexes)) }
        }
        return plan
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
    }

    /// Counts, then the sampled reads on `workers` parallel child tasks. Nil when cancelled.
    private nonisolated static func gather(from source: any LibrarySizeSource, workers: Int) async -> Gathered? {
        if Task.isCancelled { return nil }
        let photos = source.photoCount()
        let videos = source.videoCount()
        var counts = source.videoStratumCounts()
        // A source that gives a different number of strata gets zero for the missing ones.
        if counts.count < strata.count { counts += Array(repeating: 0, count: strata.count - counts.count) }
        counts = Array(counts.prefix(strata.count))

        let plan = samplePlan(photoCount: photos, stratumCounts: counts)
        let buckets = distribute(plan, workers: workers)
        let results = await withTaskGroup(of: [GroupSizes].self) { group -> [GroupSizes] in
            for bucket in buckets where !bucket.isEmpty {
                group.addTask {
                    var out: [GroupSizes] = []
                    for item in bucket {
                        if Task.isCancelled { break }
                        out.append(GroupSizes(group: item.group, sizes: source.sampleSizes(group: item.group, indexes: item.indexes)))
                    }
                    return out
                }
            }
            var all: [GroupSizes] = []
            for await part in group { all += part }
            return all
        }
        if Task.isCancelled { return nil }

        var photoSamples: [Int64] = []
        var strataSamples: [[Int64]] = Array(repeating: [], count: strata.count)
        var reads = 0
        for result in results {
            reads += result.sizes.count
            let good = result.sizes.compactMap { $0 }
            switch result.group {
            case .photos:
                photoSamples += good
            case .videos(let stratum):
                if stratum >= 0, stratum < strataSamples.count { strataSamples[stratum] += good }
            }
        }
        let strataOut = (0..<strata.count).map { Stratum(count: counts[$0], samples: strataSamples[$0]) }
        return Gathered(photos: photos, videos: videos, photoSamples: photoSamples, strata: strataOut, reads: reads)
    }

    #if DEBUG
    private nonisolated static let log = Logger(subsystem: "com.cloudfull.app", category: "LibrarySizeEstimator")
    #endif
}

/// The real photo library, read through PhotoKit. Each call makes its own lazy fetch, so no `PHFetchResult` or
/// `PHAsset` crosses a task. Counts use `count` only. A sample uses `objects(at:)`, which is random access.
struct PhotoKitLibrarySource: LibrarySizeSource {
    func photoCount() -> Int {
        PHAsset.fetchAssets(with: .image, options: nil).count
    }

    func videoCount() -> Int {
        PHAsset.fetchAssets(with: .video, options: nil).count
    }

    func videoStratumCounts() -> [Int] {
        LibrarySizeEstimator.strata.indices.map { fetchVideos(stratum: $0).count }
    }

    func sampleSizes(group: LibrarySampleGroup, indexes: [Int]) -> [Int64?] {
        let result: PHFetchResult<PHAsset>
        switch group {
        case .photos: result = fetchPhotos()
        case .videos(let stratum): result = fetchVideos(stratum: stratum)
        }
        let valid = indexes.filter { $0 >= 0 && $0 < result.count }
        guard !valid.isEmpty else { return [] }
        var sizes: [Int64?] = []
        for asset in result.objects(at: IndexSet(valid)) {
            if Task.isCancelled { break }
            sizes.append(PhotoLibraryService.allResourcesBytes(for: asset))
        }
        return sizes
    }

    private func fetchPhotos() -> PHFetchResult<PHAsset> {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        return PHAsset.fetchAssets(with: .image, options: options)
    }

    private func fetchVideos(stratum: Int) -> PHFetchResult<PHAsset> {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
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
        return PHAsset.fetchAssets(with: .video, options: options)
    }
}
