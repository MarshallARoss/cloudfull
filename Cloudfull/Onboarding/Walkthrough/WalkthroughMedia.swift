//
//  WalkthroughMedia.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import AVFoundation
import Photos
import SwiftUI
import UIKit

/// Library reads for the walk-through. Both run off the main actor.
enum WalkthroughLibrary {

    #if DEBUG
    /// How many local checks the last `candidates()` ran (Debug timing line).
    nonisolated(unsafe) static var debugLastChecked = 0
    #endif

    /// How many videos the library holds, up to 3. The walk-through needs
    /// only "3 or more", so Photos stops looking after 3.
    nonisolated static func videoCount() async -> Int {
        await Task.detached(priority: .userInitiated) {
            let options = PHFetchOptions()
            options.fetchLimit = 3
            return PHAsset.fetchAssets(with: .video, options: options).count
        }.value
    }

    /// A random sample of up to `sample` distinct videos from the newest
    /// `newestPool` videos, plus the favorite videos (newest first, at most
    /// 5). Local availability is checked only as far as
    /// `WalkthroughPicker.resolveLocal` needs (3 local videos, at most 8
    /// checks); every other candidate is marked not local. The newest video is always in the
    /// sample (index 0 is always taken), so the picker can choose video 3
    /// from it. Photos reads only the newest `newestPool` videos, never
    /// the whole library.
    nonisolated static func candidates(sample: Int = 24, newestPool: Int = 50) async -> [WalkthroughPicker.Candidate] {
        await Task.detached(priority: .userInitiated) {
            #if DEBUG
            let begun = ContinuousClock.now
            #endif
            let newestFirst = PHFetchOptions()
            newestFirst.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            newestFirst.fetchLimit = newestPool
            let result = PHAsset.fetchAssets(with: .video, options: newestFirst)
            let total = result.count
            #if DEBUG
            DiagnosticsLog.shared.log("OnboardingTiming", "candidates_newest_fetch_ms_\(WalkthroughMedia.ms(since: begun))_count_\(total)")
            #endif
            guard total > 0 else { return [] }
            let wanted = min(sample, total)
            // Index 0 is the newest video: always a candidate (video 3 falls back to it).
            var indexes: Set<Int> = [0]
            while indexes.count < wanted {
                indexes.insert(Int.random(in: 0..<total))
            }
            var assets: [String: PHAsset] = [:]
            #if DEBUG
            let objectsStart = ContinuousClock.now
            #endif
            for index in indexes.sorted() {
                let asset = result.object(at: index)
                assets[asset.localIdentifier] = asset
            }
            #if DEBUG
            DiagnosticsLog.shared.log("OnboardingTiming", "candidates_objects_ms_\(WalkthroughMedia.ms(since: objectsStart))_n_\(assets.count)")
            let favoritesStart = ContinuousClock.now
            #endif
            let favorites = PHFetchOptions()
            favorites.predicate = NSPredicate(format: "favorite == YES")
            favorites.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            favorites.fetchLimit = 5
            PHAsset.fetchAssets(with: .video, options: favorites).enumerateObjects { asset, _, _ in
                assets[asset.localIdentifier] = asset
            }
            #if DEBUG
            DiagnosticsLog.shared.log("OnboardingTiming", "candidates_favorites_ms_\(WalkthroughMedia.ms(since: favoritesStart))_total_\(assets.count)")
            #endif
            // No local check yet: each one costs about 58 ms (it reads the
            // asset's resources). `resolveLocal` checks only as many as
            // the picker needs.
            let unchecked = assets.values.map { asset in
                WalkthroughPicker.Candidate(
                    id: asset.localIdentifier, isLocal: false,
                    isFavorite: asset.isFavorite, created: asset.creationDate)
            }
            var rng = SystemRandomNumberGenerator()
            let resolved = WalkthroughPicker.resolveLocal(unchecked, using: &rng) { id in
                #if DEBUG
                let checkStart = ContinuousClock.now
                #endif
                let local = assets[id].map { PhotoLibraryService.isOriginalLocallyAvailable(asset: $0) } ?? false
                #if DEBUG
                DiagnosticsLog.shared.log("OnboardingTiming", "local_check_ms_\(WalkthroughMedia.ms(since: checkStart))_local_\(local)")
                #endif
                return local
            }
            #if DEBUG
            WalkthroughLibrary.debugLastChecked = resolved.checked
            DiagnosticsLog.shared.log("OnboardingTiming", "candidates_total_ms_\(WalkthroughMedia.ms(since: begun))_checked_\(resolved.checked)")
            #endif
            return resolved.candidates
        }.value
    }
}

/// Chooses the walk-through videos. Pure.
enum WalkthroughPicker {
    struct Candidate: Equatable, Sendable {
        let id: String
        var isLocal: Bool
        var isFavorite = false
        var created: Date? = nil
    }

    /// Marks which candidates are local, checking as few as possible. The
    /// featured candidate (video 3) is never checked: it plays third whether
    /// or not it is local. The other candidates are checked one at a time, in
    /// random order, until `needed` local ones are found (videos 1 and 2,
    /// plus one local spare for a replacement) or `maxChecks` checks ran.
    /// Candidates not checked keep `isLocal == false`. The cap matters when
    /// most videos live only in iCloud ("Optimize iPhone Storage"): each
    /// check costs about 58 ms, so a library with few local videos must not
    /// check every candidate. `checked` is how many times `isLocal` was called.
    static func resolveLocal<R: RandomNumberGenerator>(
        _ c: [Candidate], needed: Int = 3, maxChecks: Int = 8,
        using rng: inout R, isLocal: (String) -> Bool
    ) -> (candidates: [Candidate], checked: Int) {
        let third = featured(c)
        var result = c.map { Candidate(id: $0.id, isLocal: false, isFavorite: $0.isFavorite, created: $0.created) }
        let order = c.indices.filter { c[$0].id != third?.id }.shuffled(using: &rng)
        var found = 0
        var checked = 0
        for index in order {
            if found >= needed || checked >= maxChecks { break }
            checked += 1
            if isLocal(c[index].id) {
                result[index].isLocal = true
                found += 1
            }
        }
        return (result, checked)
    }

    /// Video 3 (the Keep and Share videos): a favorite video (the newest
    /// favorite), else the newest video. Nil for no candidates. A candidate
    /// with no date counts as the oldest; the first one in the list wins a tie.
    static func featured(_ c: [Candidate]) -> Candidate? {
        func newest(_ list: [Candidate]) -> Candidate? {
            var best: Candidate?
            for item in list {
                guard let current = best else { best = item; continue }
                if (item.created ?? .distantPast) > (current.created ?? .distantPast) { best = item }
            }
            return best
        }
        return newest(c.filter(\.isFavorite)) ?? newest(c)
    }

    /// The order of the videos: videos 1 and 2 are local videos first
    /// (shuffled), then non-local ones (shuffled); video 3 is `featured`.
    /// The rest follow as spares, in the same order. Up to `count`; fewer
    /// candidates than `count` returns all of them.
    static func choose<R: RandomNumberGenerator>(_ c: [Candidate], count: Int = 3, using rng: inout R) -> [String] {
        let third = featured(c)
        let others = c.filter { $0.id != third?.id }
        let locals = others.filter { $0.isLocal }.shuffled(using: &rng)
        let remote = others.filter { !$0.isLocal }.shuffled(using: &rng)
        var ordered = (locals + remote).map(\.id)
        if let third { ordered.insert(third.id, at: min(2, ordered.count)) }
        return Array(ordered.prefix(count))
    }
}


/// Runs `WalkthroughLibrary.candidates()` early, at the Photos grant, in
/// parallel with the 3-video count, so the walk-through finds the answer
/// ready. `start()` begins the work once (only for full access: the store
/// calls it only then). `take()` hands the walk-through that same task's
/// answer and forgets it, or runs a fresh read when nothing was started
/// (or the answer is too old: the library may have changed).
@MainActor
final class WalkthroughCandidatesPrefetch {
    static let shared = WalkthroughCandidatesPrefetch()

    /// An answer older than this is read again.
    static let maxAge: Duration = .seconds(120)

    private let fetch: @Sendable () async -> [WalkthroughPicker.Candidate]
    private var task: Task<[WalkthroughPicker.Candidate], Never>?
    private var startedAt: ContinuousClock.Instant?
    private let now: () -> ContinuousClock.Instant
    /// How many reads ran (tests).
    private(set) var runs = 0

    init(fetch: @escaping @Sendable () async -> [WalkthroughPicker.Candidate] = { await WalkthroughLibrary.candidates() },
         now: @escaping () -> ContinuousClock.Instant = { ContinuousClock.now }) {
        self.fetch = fetch
        self.now = now
    }

    /// True while a started read waits to be taken.
    var isStarted: Bool { task != nil }

    /// Begins the read, once. A second call while one is waiting does nothing.
    func start() {
        if let startedAt, task != nil, startedAt.duration(to: now()) < Self.maxAge { return }
        runs += 1
        startedAt = now()
        let fetch = fetch
        task = Task(priority: .userInitiated) { await fetch() }
    }

    /// Drops the read (waiting or finished, possibly an empty answer from a library that had not loaded) and starts a
    /// new one. The recount calls it when the second count finds videos (1.3.5).
    func restart() {
        task?.cancel()
        task = nil
        startedAt = nil
        start()
    }

    /// The answer of the started read, or of a fresh one. The read is
    /// forgotten: the next walk-through (a replay) reads again.
    func take() async -> [WalkthroughPicker.Candidate] {
        if task == nil || (startedAt.map { $0.duration(to: now()) >= Self.maxAge } ?? true) { start() }
        guard let task else { return await fetch() }
        self.task = nil
        startedAt = nil
        return await task.value
    }
}

/// The PhotoKit calls `WalkthroughMedia.load()` makes. `live` calls
/// PhotoKit; unit tests pass fakes.
struct WalkthroughMediaSource: Sendable {
    /// The sampled videos (see `WalkthroughLibrary.candidates`).
    var candidates: @Sendable () async -> [WalkthroughPicker.Candidate]
    /// The summed file size of these videos, read off the main actor.
    var binBytes: @Sendable ([String]) async -> Int64
    /// Poster frames for one video at a pixel size, the fast frame first
    /// and then the sharp one. The stream finishes after the last frame.
    var poster: @Sendable (_ id: String, _ pixelSize: CGSize) -> AsyncStream<UIImage>
    /// A playable item for one video, or nil (gone, or PhotoKit failed).
    var playerItem: @Sendable (_ id: String) async -> AVPlayerItem?

    static let live = WalkthroughMediaSource(
        candidates: { await WalkthroughCandidatesPrefetch.shared.take() },
        binBytes: { ids in
            await Task.detached(priority: .userInitiated) {
                ids.reduce(Int64(0)) { sum, id in
                    guard let asset = PhotoLibraryService.fetchAsset(id) else { return sum }
                    return sum + PhotoLibraryService.assetSize(for: asset).bytes
                }
            }.value
        },
        poster: { id, size in WalkthroughPoster.stream(for: id, pixelSize: size) },
        playerItem: { id in await PhotoLibraryService.shared.playerItem(for: id) }
    )
}

/// Poster frames in the card's own shape. `PhotoLibraryService.thumbnail`
/// asks for a square target; the card shows the video with aspect fill
/// in a 306 x 513 portrait frame, so the poster asks for that shape with
/// `.aspectFill` and then fills the card the same way the video layer
/// does (`.resizeAspectFill`, centred). Nothing jumps when the video
/// replaces it.
enum WalkthroughPoster {

    /// PhotoKit's fast (degraded) frame comes first, then the sharp one.
    /// iCloud is allowed. The stream ends on the sharp frame, an error,
    /// cancellation, or after 20 seconds (the same bound as
    /// `PhotoLibraryService.withPhotoKitTimeout`).
    nonisolated static func stream(for id: String, pixelSize: CGSize) -> AsyncStream<UIImage> {
        AsyncStream { continuation in
            let request = PosterRequestBox()
            #if DEBUG
            let requested = ContinuousClock.now
            #endif
            let task = Task.detached(priority: .userInitiated) {
                guard let asset = PhotoLibraryService.fetchAsset(id) else {
                    continuation.finish()
                    return
                }
                let options = PHImageRequestOptions()
                options.deliveryMode = .opportunistic
                options.resizeMode = .fast
                options.isNetworkAccessAllowed = true
                options.isSynchronous = false
                let requestID = PHImageManager.default().requestImage(
                    for: asset, targetSize: pixelSize, contentMode: .aspectFill, options: options
                ) { image, info in
                    if let image { continuation.yield(image) }
                    let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                    #if DEBUG
                    let inCloud = (info?[PHImageResultIsInCloudKey] as? Bool) ?? false
                    DiagnosticsLog.shared.log("OnboardingTiming", "poster_frame_\(id.prefix(8))_hasImage_\(image != nil)_degraded_\(degraded)_inCloud_\(inCloud)_ms_\(WalkthroughMedia.ms(since: requested))")
                    #endif
                    if !degraded { continuation.finish() }
                }
                request.set(requestID)
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
                request.cancel()
            }
        }
    }
}

extension WalkthroughPoster {
    /// Scales the image down (never up) and centre-crops it to the
    /// shape of `size`, at most `size` pixels. The video layer fills the
    /// card the same way (`.resizeAspectFill`, centred), so the poster
    /// and the first frame line up. Safe off the main actor.
    nonisolated static func fitted(_ image: UIImage, to size: CGSize) -> UIImage {
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        guard pixels.width > 0, pixels.height > 0, size.width > 0, size.height > 0 else { return image }
        // The largest card-shaped rect inside the image, centred.
        let targetAspect = size.width / size.height
        var crop = CGSize(width: pixels.width, height: pixels.width / targetAspect)
        if crop.height > pixels.height {
            crop = CGSize(width: pixels.height * targetAspect, height: pixels.height)
        }
        let scale = min(1, size.width / crop.width)
        let output = CGSize(width: (crop.width * scale).rounded(), height: (crop.height * scale).rounded())
        if abs(output.width - pixels.width) < 1, abs(output.height - pixels.height) < 1 { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let drawScale = output.width / crop.width
        let drawn = CGSize(width: pixels.width * drawScale, height: pixels.height * drawScale)
        let origin = CGPoint(x: (output.width - drawn.width) / 2, y: (output.height - drawn.height) / 2)
        return UIGraphicsImageRenderer(size: output, format: format).image { _ in
            image.draw(in: CGRect(origin: origin, size: drawn))
        }
    }
}

/// Holds one PhotoKit image request id so the stream can cancel it.
private final class PosterRequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var id: PHImageRequestID = PHInvalidImageRequestID
    private var cancelled = false

    func set(_ newID: PHImageRequestID) {
        lock.lock()
        id = newID
        let cancelNow = cancelled
        lock.unlock()
        if cancelNow { PHImageManager.default().cancelImageRequest(newID) }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let current = id
        lock.unlock()
        if current != PHInvalidImageRequestID { PHImageManager.default().cancelImageRequest(current) }
    }
}

/// The three videos of the walk-through: players, posters and the Bin
/// size. Every player is muted and loops. A local video plays a copy with
/// no audio track (`silentAsset(from:requiredTrackIDs:)`). An iCloud video
/// streams its normal item, muted (the person's music may stop: the owner
/// accepts that). A video that cannot load at all is replaced once, and
/// then the slot stays empty.
///
/// Load order (`load()`): choose the videos; start the Bin size and the
/// three posters at once (small and fast, so the 3.0 s fallback and the
/// Bin sheet at 9.40 s have them); then build the players one after the
/// other. Each result is published as it arrives.
///
/// The walk-through does compete with the feed's own preroll: the feed
/// prepares its first pages while this screen plays. The players keep
/// that pressure small: one item downloads at a time, each item buffers
/// only `forwardBuffer` seconds ahead, and only the visible page plays.
@MainActor
final class WalkthroughMedia: ObservableObject {
    @Published private(set) var ids: [String] = []
    @Published private(set) var players: [AVQueuePlayer?] = [nil, nil, nil]
    @Published private(set) var ready: [Bool] = [false, false, false]
    @Published private(set) var posters: [UIImage?] = [nil, nil, nil]
    @Published private(set) var binBytes: Int64 = 0

    /// The card's size in pixels (306 x 513 points at 3x). Posters are
    /// requested at this size and then cut down to it.
    nonisolated static let posterPixelSize = CGSize(width: 918, height: 1539)
    /// Seconds each looping item buffers ahead.
    nonisolated static let forwardBuffer: TimeInterval = 2
    /// A cap near the card's pixel size. AVPlayerItem.h: it applies only
    /// to HTTP Live Streaming assets; a local file still decodes at its
    /// own size.
    nonisolated static let maximumResolution = CGSize(width: 1539, height: 1539)

    /// Player engine work (create, play, pause, seek, loop off, the last
    /// release) runs here, never on the main actor, for the same
    /// engine-lock reason as the feed's `playerWorkQueue` (see
    /// `PlayerPageView.swift`).
    nonisolated static let workQueue = DispatchQueue(label: "com.cloudfull.walkthrough-player-work", qos: .userInitiated)

    #if DEBUG
    /// Whole milliseconds since `start` (Debug timing lines only).
    nonisolated static func ms(since start: ContinuousClock.Instant) -> Int {
        let d = start.duration(to: .now).components
        return Int(d.seconds) * 1000 + Int(d.attoseconds / 1_000_000_000_000_000)
    }
    /// When the current `performLoad` began (Debug timing lines only).
    private var loadStartedAt = ContinuousClock.now
    #endif

    private let source: WalkthroughMediaSource
    private let rank: @Sendable ([WalkthroughPicker.Candidate]) -> [String]

    private var loopers: [AVPlayerLooper?] = [nil, nil, nil]
    /// Every sampled id, best first. Spare ids replace a dead pick.
    private var pool: [String] = []
    private var used: Set<String> = []
    /// Slots that already used their one replacement.
    private var replaced: Set<Int> = []
    /// Slots whose replacement also failed. A restart does not retry them.
    /// True once the ids are chosen (they may be fewer than 3).
    @Published private(set) var loadSettled = false
    /// The load finished and found nothing to show: the walk-through must not play over empty tiles.
    var settledEmpty: Bool { loadSettled && ids.isEmpty }
    @Published private(set) var deadSlots: Set<Int> = []
    /// Slots `release(page:)` freed since the last `load()` call. A player
    /// that arrives for one of them is dropped.
    private var released: Set<Int> = []
    private var loadTask: Task<Void, Never>?
    private var loadGeneration = 0
    /// Bumped by `cancelAndRelease()`.
    private var cancelEpoch = 0
    private var posterTasks: [Task<Void, Never>?] = [nil, nil, nil]
    private var binTask: Task<Void, Never>?
    /// The page `play(page:)` asked for, so a player that arrives late
    /// starts at once. nil after `pauseAll()`.
    private var activePage: Int?

    /// - Parameters:
    ///   - source: the PhotoKit calls (fakes in tests).
    ///   - rank: orders the sampled candidates, best first. The default is
    ///     `WalkthroughPicker.choose` over all of them (the candidates found
    ///     local by the capped check first, shuffled; the rest after them).
    init(
        source: WalkthroughMediaSource = .live,
        rank: @escaping @Sendable ([WalkthroughPicker.Candidate]) -> [String] = { candidates in
            var rng = SystemRandomNumberGenerator()
            return WalkthroughPicker.choose(candidates, count: candidates.count, using: &rng)
        }
    ) {
        self.source = source
        self.rank = rank
    }

    /// Chooses the videos on the first call. A later call (after a
    /// restart) keeps the same videos and rebuilds the players that
    /// `release(page:)` or `cancelAndRelease()` freed. A call while another runs
    /// waits for that one, then runs one more pass if a slot still needs
    /// a player. Cancelling the calling task calls `cancelAndRelease()` (the view's
    /// `stopLoading()` does this).
    func load() async {
        released.removeAll()
        await withTaskCancellationHandler {
            await runPasses()
        } onCancel: { [weak self] in
            Task { @MainActor in self?.cancelAndRelease() }
        }
    }

    private func runPasses() async {
        // A `cancelAndRelease()` after this call began ends this call too,
        // so a caller still waiting does not build players again.
        let epoch = cancelEpoch
        repeat {
            if let running = loadTask {
                await running.value
            } else {
                loadGeneration += 1
                let generation = loadGeneration
                let task = Task<Void, Never> { [weak self] in
                    await self?.performLoad()
                    // Cleared here, not by the caller, so a waiting caller
                    // never sees a finished task as still running. Only
                    // its own generation: an old, cancelled task that ends
                    // late must not clear a newer one.
                    if let self, self.loadGeneration == generation { self.loadTask = nil }
                }
                loadTask = task
                await task.value
            }
        } while needsPass && !Task.isCancelled && epoch == cancelEpoch
    }

    /// Stops the load (PhotoKit requests, posters, the Bin size) and frees
    /// every player on the work queue (pause, `disableLooping`, the last
    /// reference dropped there). The stored load task is cleared, so a
    /// later `load()` (a restart, or a replay from Settings) starts fresh
    /// and builds every player again. The videos stay chosen. The view
    /// calls this from `onDisappear`.
    func cancelAndRelease() {
        cancelEpoch += 1
        loadTask?.cancel()
        loadTask = nil
        loadGeneration += 1
        for task in posterTasks { task?.cancel() }
        posterTasks = [nil, nil, nil]
        binTask?.cancel()
        binTask = nil
        activePage = nil
        for i in players.indices { freeSlot(i) }
    }

    /// Drops a slot's player on the main actor and stops it on the work
    /// queue. The closure holds the last reference, so the player and its
    /// looper are freed there too, as in the feed.
    private func freeSlot(_ i: Int) {
        let player = players[i]
        let looper = loopers[i]
        loopers[i] = nil
        players[i] = nil
        ready[i] = false
        if activePage == i { activePage = nil }
        guard player != nil || looper != nil else { return }
        Self.workQueue.async {
            player?.pause()
            looper?.disableLooping()
            player?.removeAllItems()
        }
    }

    /// True when the slot has no video and none is coming: its pick and its
    /// spare both failed, or the load settled with fewer ids than this slot.
    func settledEmpty(slot i: Int) -> Bool {
        if deadSlots.contains(i) { return true }
        return loadSettled && !ids.indices.contains(i)
    }

    /// A slot that should have a player and has none.
    private var needsPass: Bool {
        guard !ids.isEmpty else { return false }
        return ids.indices.contains { i in
            players[i] == nil && !deadSlots.contains(i) && !released.contains(i)
        }
    }

    private func performLoad() async {
        #if DEBUG
        loadStartedAt = ContinuousClock.now
        #endif
        if ids.isEmpty {
            let candidates = await source.candidates()
            #if DEBUG
            DiagnosticsLog.shared.log("OnboardingTiming", "candidates_ms_\(Self.ms(since: loadStartedAt))_count_\(candidates.count)_checked_\(WalkthroughLibrary.debugLastChecked)_local_\(candidates.filter(\.isLocal).count)")
            #endif
            guard ids.isEmpty, !Task.isCancelled else { return }
            pool = rank(candidates)
            ids = Array(pool.prefix(3))
            #if DEBUG
            let chosen = Dictionary(candidates.map { ($0.id, $0.isLocal) }, uniquingKeysWith: { a, _ in a })
            DiagnosticsLog.shared.log("OnboardingTiming", "chosen_local_" + ids.map { String(chosen[$0] ?? false) }.joined(separator: "_"))
            #endif
            used = Set(ids)
            refreshBinBytes()
        } else if binTask == nil, binBytes == 0 {
            // A cancelled load may have stopped the first read.
            refreshBinBytes()
        }
        loadSettled = true

        if Task.isCancelled { return }
        for i in ids.indices where posters[i] == nil {
            startPoster(slot: i)
        }

        // Players one after the other: one download at a time.
        for i in ids.indices {
            while players[i] == nil, !deadSlots.contains(i), !released.contains(i) {
                if Task.isCancelled { return }
                let id = ids[i]
                let result = await buildPlayer(for: id)
                #if DEBUG
                DiagnosticsLog.shared.log("OnboardingTiming", "player_slot\(i)_built_ms_\(Self.ms(since: loadStartedAt))")
                #endif
                if Task.isCancelled {
                    // A cancelled request returns nil: not a dead video.
                    if case .player(let built) = result { Self.workQueue.async { built.discard() } }
                    return
                }
                guard ids.indices.contains(i), ids[i] == id else { break }
                switch result {
                case .player(let built):
                    publish(built, slot: i)
                case .dead:
                    guard !replaced.contains(i), let next = pool.first(where: { !used.contains($0) }) else {
                        deadSlots.insert(i)
                        break
                    }
                    replaced.insert(i)
                    used.insert(next)
                    ids[i] = next
                    posters[i] = nil
                    startPoster(slot: i)
                    if i < 2 { refreshBinBytes() }
                }
            }
        }

        // The frozen screenshot path awaits `load()` and expects posters.
        for task in posterTasks { await task?.value }
        await binTask?.value
    }

    private func refreshBinBytes() {
        let firstTwo = Array(ids.prefix(2))
        binTask?.cancel()
        binTask = Task { [weak self, source] in
            let bytes = await source.binBytes(firstTwo)
            guard let self, !Task.isCancelled, Array(self.ids.prefix(2)) == firstTwo else { return }
            self.binBytes = bytes
        }
    }

    private func startPoster(slot i: Int) {
        let id = ids[i]
        posterTasks[i]?.cancel()
        let stream = source.poster(id, Self.posterPixelSize)
        #if DEBUG
        let posterRequested = ContinuousClock.now
        let startedAt = loadStartedAt
        #endif
        posterTasks[i] = Task { [weak self] in
            for await image in stream {
                #if DEBUG
                DiagnosticsLog.shared.log("OnboardingTiming", "poster_slot\(i)_received_ms_\(Self.ms(since: posterRequested))_sinceLoadStart_\(Self.ms(since: startedAt))")
                #endif
                // Cut down off the main actor: an aspect-fill frame of a
                // landscape video is about 2736 x 1539 (17 MB decoded).
                let small = await Task.detached(priority: .userInitiated) {
                    WalkthroughPoster.fitted(image, to: WalkthroughMedia.posterPixelSize)
                }.value
                guard let self, !Task.isCancelled, self.ids.indices.contains(i), self.ids[i] == id else { return }
                self.posters[i] = small
            }
        }
    }

    private func publish(_ built: BuiltPlayer, slot i: Int) {
        if released.contains(i) {
            // The page scrolled away while this player was built.
            Self.workQueue.async { built.discard() }
            return
        }
        loopers[i] = built.looper
        players[i] = built.player
        if activePage == i {
            let player = built.player
            Self.workQueue.async { player.play() }
        }
    }

    private enum BuildResult {
        case player(BuiltPlayer)
        /// The video cannot load.
        case dead
    }

    /// Builds one muted looping player. The PhotoKit request and the
    /// composition build run off the main actor; only the item's `asset`
    /// and `videoComposition` reads and the new item's init (main-actor
    /// API in the SDK) run here. A local video plays its silent copy; the
    /// PhotoKit item itself never reaches a player then (its audio track
    /// could start the audio session). A stream plays its own asset, muted.
    private func buildPlayer(for id: String) async -> BuildResult {
        guard let item = await source.playerItem(id) else { return .dead }
        let videoComposition = item.videoComposition
        let required = Self.requiredTrackIDs(of: videoComposition)
        // A local file plays its silent copy. A stream (iCloud) has none:
        // it plays the item's own asset, muted.
        let silent = await Self.silentAsset(from: item.asset, requiredTrackIDs: required)
        if Task.isCancelled { return .dead }
        let template = AVPlayerItem(asset: silent ?? item.asset)
        template.videoComposition = videoComposition
        let built = await withCheckedContinuation { (continuation: CheckedContinuation<BuiltPlayer, Never>) in
            Self.workQueue.async {
                let player = AVQueuePlayer()
                player.isMuted = true
                player.preventsDisplaySleepDuringVideoPlayback = false
                player.automaticallyWaitsToMinimizeStalling = true
                Self.configure(template)
                let looper = AVPlayerLooper(player: player, templateItem: template)
                for looped in looper.loopingPlayerItems { Self.configure(looped) }
                continuation.resume(returning: BuiltPlayer(player: player, looper: looper))
            }
        }
        return .player(built)
    }

    private nonisolated static func configure(_ item: AVPlayerItem) {
        item.preferredForwardBufferDuration = forwardBuffer
        item.preferredMaximumResolution = maximumResolution
    }

    /// Every source track an edit's `videoComposition` reads.
    /// AVVideoCompositing.h: each instruction may name
    /// `requiredSourceTrackIDs` (video frames) and
    /// `requiredSourceSampleDataTrackIDs` (sample data, for example
    /// metadata); a built-in instruction also names one track per
    /// `layerInstructions` entry.
    static func requiredTrackIDs(of videoComposition: AVVideoComposition?) -> Set<CMPersistentTrackID> {
        guard let videoComposition else { return [] }
        var ids = Set<CMPersistentTrackID>()
        for instruction in videoComposition.instructions {
            if let values = instruction.requiredSourceTrackIDs ?? nil {
                for value in values {
                    if let number = value as? NSNumber { ids.insert(number.int32Value) }
                }
            }
            if let numbers = instruction.requiredSourceSampleDataTrackIDs {
                for number in numbers { ids.insert(number.int32Value) }
            }
            if let builtIn = instruction as? AVVideoCompositionInstruction {
                for layer in builtIn.layerInstructions { ids.insert(layer.trackID) }
            }
        }
        ids.remove(kCMPersistentTrackID_Invalid)
        return ids
    }

    /// A copy of the asset with no audio track, so the player has nothing
    /// that needs the audio session. The app's category is `.playback`
    /// (not mixable); a player with sound could stop the person's music.
    ///
    /// - A PhotoKit `AVComposition` (slow motion, time-lapse) is copied
    ///   whole, so its time mapping stays, and its audio tracks are
    ///   removed.
    /// - A local file gets a new composition with only its ENABLED video
    ///   tracks (same track id, time range, transform and natural size).
    ///   A disabled video track (the Cinematic auxiliary track, an
    ///   alternate-group track) and metadata tracks are left out, because
    ///   a composition track is enabled by default. A track named in
    ///   `requiredTrackIDs` (read by the item's `videoComposition`) is
    ///   copied too, with its enabled state from the source. The format
    ///   descriptions stay, so HDR stays.
    /// - Anything else (a stream, a load error, a required track that
    ///   cannot be copied) returns nil. The caller then plays the item's
    ///   own asset, muted.
    nonisolated static func silentAsset(from asset: AVAsset, requiredTrackIDs: Set<CMPersistentTrackID> = []) async -> AVAsset? {
        do {
            let composition: AVMutableComposition
            if let source = asset as? AVComposition {
                guard let copy = source.mutableCopy() as? AVMutableComposition else { return nil }
                for track in copy.tracks(withMediaType: .audio) { copy.removeTrack(track) }
                composition = copy
            } else if let urlAsset = asset as? AVURLAsset, urlAsset.url.isFileURL {
                var kept: [(track: AVAssetTrack, enabled: Bool)] = []
                for track in try await urlAsset.load(.tracks) where track.mediaType != .audio {
                    let enabled = try await track.load(.isEnabled)
                    if (track.mediaType == .video && enabled) || requiredTrackIDs.contains(track.trackID) {
                        kept.append((track, enabled))
                    }
                }
                guard let first = kept.first(where: { $0.track.mediaType == .video && $0.enabled })?.track else { return nil }
                composition = AVMutableComposition()
                for (track, enabled) in kept {
                    let (range, transform) = try await track.load(.timeRange, .preferredTransform)
                    guard let copy = composition.addMutableTrack(withMediaType: track.mediaType, preferredTrackID: track.trackID) else {
                        return nil
                    }
                    try copy.insertTimeRange(range, of: track, at: range.start)
                    copy.preferredTransform = transform
                    copy.isEnabled = enabled
                }
                composition.naturalSize = try await first.load(.naturalSize)
            } else {
                return nil
            }
            guard !composition.tracks(withMediaType: .video).isEmpty else { return nil }
            return composition
        } catch {
            return nil
        }
    }

    /// Sets one page's `isReadyForDisplay` (from `PlayerLayerView`).
    func setReady(_ isReady: Bool, page: Int) {
        guard ready.indices.contains(page), ready[page] != isReady else { return }
        ready[page] = isReady
        #if DEBUG
        DiagnosticsLog.shared.log("OnboardingTiming", "slot\(page)_readyForDisplay_\(isReady)_sinceLoadStart_ms_\(Self.ms(since: loadStartedAt))")
        #endif
    }

    /// Plays only this page and pauses the others. A player that is not
    /// built yet starts when it arrives.
    func play(page: Int) {
        activePage = page
        let snapshot = players
        Self.workQueue.async {
            for (i, player) in snapshot.enumerated() {
                if i == page { player?.play() } else { player?.pause() }
            }
        }
    }

    /// Frees a page's player after it scrolled away. A player still being
    /// built for this page is dropped when it arrives.
    func release(page: Int) {
        guard players.indices.contains(page) else { return }
        released.insert(page)
        freeSlot(page)
    }

    func pauseAll() {
        activePage = nil
        let snapshot = players
        Self.workQueue.async {
            for player in snapshot { player?.pause() }
        }
    }

    /// Seeks every player to the start.
    func reset() {
        // A restart rebuilds the players that `release(page:)` freed.
        released.removeAll()
        let snapshot = players
        Self.workQueue.async {
            for player in snapshot { player?.seek(to: .zero) }
        }
    }
}

/// One built player, handed from the work queue to the main actor.
private final class BuiltPlayer: @unchecked Sendable {
    let player: AVQueuePlayer
    let looper: AVPlayerLooper

    init(player: AVQueuePlayer, looper: AVPlayerLooper) {
        self.player = player
        self.looper = looper
    }

    /// Stops a player nobody shows. Call on the work queue.
    func discard() {
        player.pause()
        looper.disableLooping()
        player.removeAllItems()
    }
}
