//
//  SizeProbe.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

#if DEBUG
import Foundation
import Photos

/// DEBUG only: measures the real library, to check what `LibrarySizeEstimator` says. It runs only with the launch
/// argument `-cloudfull-measure-size`, once per process, after Photos access is there.
///
/// It reads the size of EVERY video and of 4000 evenly spaced photos, at utility priority on 4 parallel tasks, off the
/// main actor. Everything goes to `DiagnosticsLog` under the tag `SizeProbe`. Nothing is sent anywhere. The app must
/// stay open until the line `done`.
enum SizeProbe {
    nonisolated static let argument = "-cloudfull-measure-size"
    nonisolated static let tag = "SizeProbe"
    nonisolated static let photoSamples = 4000
    /// The sample sizes the result is worked out again with, to see how many reads are needed.
    nonisolated static let photoSteps = [40, 200, 1000, 4000]
    nonisolated static let videoSteps = [8, 50, 200]
    nonisolated static let workers = 4
    nonisolated static let chunkSize = 200
    nonisolated static let progressStep = 5000

    @MainActor static var started = false

    /// Starts the measure when the argument is there, Photos can be read and it did not start yet in this process.
    @MainActor @discardableResult
    static func startIfAsked(_ status: PHAuthorizationStatus,
                             arguments: [String] = ProcessInfo.processInfo.arguments,
                             source: any LibrarySizeSource = PhotoKitLibrarySource(),
                             sourceTypes: @escaping @Sendable () -> [String] = { librarySourceTypes() },
                             log: @escaping @Sendable (String) -> Void = { DiagnosticsLog.shared.log(tag, $0) }) -> Task<Void, Never>? {
        guard arguments.contains(argument), !started, status == .authorized || status == .limited else { return nil }
        started = true
        let access = status == .limited ? "limited" : "full"
        return Task.detached(priority: .utility) {
            log("start access=\(access)")
            await run(source: source, sourceTypes: sourceTypes, log: log)
        }
    }

    /// The count, the good reads, their mean, standard deviation and sum.
    struct Stats: Equatable {
        let good: Int
        let mean: Double
        let deviation: Double
        let sum: Double

        nonisolated init(_ sizes: [Int64?]) {
            let values = sizes.compactMap { $0 }.filter { $0 > 0 }.map(Double.init)
            let total = values.reduce(0, +)
            let average = values.isEmpty ? 0 : total / Double(values.count)
            let squares = values.reduce(0) { $0 + ($1 - average) * ($1 - average) }
            good = values.count
            mean = average
            deviation = values.count > 1 ? (squares / Double(values.count - 1)).squareRoot() : 0
            sum = total
        }
    }

    /// One group of the estimator: how many assets it has, and the reads (in list order).
    struct Group {
        let name: String
        let count: Int
        let sizes: [Int64?]
        /// Count times the mean of the good reads: the bytes of the whole group.
        nonisolated var total: Double { Double(count) * Stats(sizes).mean }
        /// The same from `samples` evenly spaced reads, the way the estimator picks them.
        nonisolated func total(samples: Int) -> Double {
            let picked = LibrarySizeEstimator.evenIndexes(count: sizes.count, samples: samples).map { sizes[$0] }
            return Double(count) * Stats(picked).mean
        }
    }

    nonisolated static func run(source: any LibrarySizeSource, sourceTypes: @Sendable () -> [String],
                                log: @escaping @Sendable (String) -> Void) async {
        let clock = ContinuousClock()
        let begun = clock.now
        func seconds() -> Int { Int(begun.duration(to: clock.now).components.seconds) }

        let photoList = source.list(.photos)
        let videoLists = LibrarySizeEstimator.strata.indices.map { source.list(.videos(stratum: $0)) }
        let videoCount = videoLists.reduce(0) { $0 + $1.count }
        log("counts photos=\(photoList.count) videos=\(videoCount)")

        var videos: [Group] = []
        var videosRead = 0
        for (stratum, list) in videoLists.enumerated() {
            let sizes = await read(list, at: Array(0..<list.count)) { done in
                let before = videosRead
                videosRead += done
                if videosRead / progressStep > before / progressStep {
                    log("progress videos=\(videosRead)/\(videoCount) seconds=\(seconds())")
                }
            }
            videos.append(Group(name: "videos\(stratum)", count: list.count, sizes: sizes))
        }
        let indexes = LibrarySizeEstimator.evenIndexes(count: photoList.count, samples: photoSamples)
        let photos = Group(name: "photos", count: photoList.count, sizes: await read(photoList, at: indexes) { _ in })

        for group in [photos] + videos {
            let stats = Stats(group.sizes)
            log("group=\(group.name) count=\(group.count) reads=\(group.sizes.count) good=\(stats.good) "
                + "mean=\(whole(stats.mean)) sd=\(whole(stats.deviation)) sum=\(whole(stats.sum)) total=\(whole(group.total))")
        }
        let videoTotal = videos.reduce(0) { $0 + $1.total }
        log("total bytes=\(whole(photos.total + videoTotal)) photos=\(whole(photos.total)) videos=\(whole(videoTotal))")
        for samples in photoSteps {
            log("sample photos=\(samples) total=\(whole(photos.total(samples: samples) + videoTotal)) "
                + "photoBytes=\(whole(photos.total(samples: samples)))")
        }
        for samples in videoSteps {
            let part = videos.reduce(0) { $0 + $1.total(samples: samples) }
            log("sample videosPerGroup=\(samples) total=\(whole(photos.total + part)) videoBytes=\(whole(part))")
        }
        let estimate = await LibrarySizeEstimator.run(using: source)
        log("estimator bytes=\(estimate.estimate.map { String($0.bytes) } ?? "none") "
            + "failure=\(estimate.failure?.rawValue ?? "none") ms=\(estimate.milliseconds)")
        for line in sourceTypes() { log(line) }
        log("done seconds=\(seconds())")
    }

    /// The sizes at `indexes` in their order, read in chunks on `workers` parallel tasks. `progress` gets the number of
    /// reads of each chunk that ended.
    private nonisolated static func read(_ list: any LibrarySampleList, at indexes: [Int],
                                         progress: (Int) -> Void) async -> [Int64?] {
        let chunks = stride(from: 0, to: indexes.count, by: chunkSize).map {
            Array(indexes[$0..<min($0 + chunkSize, indexes.count)])
        }
        var out = [[Int64?]](repeating: [], count: chunks.count)
        await withTaskGroup(of: (Int, [Int64?]).self) { tasks in
            var next = 0
            func add() {
                guard next < chunks.count else { return }
                let number = next, chunk = chunks[next]
                next += 1
                tasks.addTask { (number, autoreleasepool { list.sizes(at: chunk) }) }
            }
            for _ in 0..<workers { add() }
            for await (number, sizes) in tasks {
                out[number] = sizes
                progress(sizes.count)
                add()
            }
        }
        return out.flatMap { $0 }
    }

    /// The assets per `sourceType`: with the default fetch (what the estimator counts) and with all sources asked for.
    nonisolated static func librarySourceTypes() -> [String] {
        let all = PHFetchOptions()
        all.includeAssetSourceTypes = [.typeUserLibrary, .typeCloudShared, .typeiTunesSynced]
        return [("default", PHFetchOptions()), ("all", all)].map { name, options in
            var userLibrary = 0, cloudShared = 0, synced = 0, other = 0
            PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in
                if asset.sourceType.contains(.typeUserLibrary) { userLibrary += 1 }
                else if asset.sourceType.contains(.typeCloudShared) { cloudShared += 1 }
                else if asset.sourceType.contains(.typeiTunesSynced) { synced += 1 }
                else { other += 1 }
            }
            return "sourceType fetch=\(name) userLibrary=\(userLibrary) cloudShared=\(cloudShared) "
                + "iTunesSynced=\(synced) other=\(other)"
        }
    }

    private nonisolated static func whole(_ value: Double) -> String { String(format: "%.0f", value) }
}
#endif
