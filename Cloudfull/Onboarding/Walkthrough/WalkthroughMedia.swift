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

    /// How many videos the library holds.
    nonisolated static func videoCount() async -> Int {
        await Task.detached(priority: .utility) {
            PHAsset.fetchAssets(with: .video, options: nil).count
        }.value
    }

    /// A random sample of up to `sample` distinct videos, each marked
    /// local or not.
    nonisolated static func candidates(sample: Int = 24) async -> [WalkthroughPicker.Candidate] {
        await Task.detached(priority: .userInitiated) {
            let result = PHAsset.fetchAssets(with: .video, options: nil)
            let total = result.count
            guard total > 0 else { return [] }
            let wanted = min(sample, total)
            var indexes = Set<Int>()
            while indexes.count < wanted {
                indexes.insert(Int.random(in: 0..<total))
            }
            return indexes.sorted().map { index in
                let asset = result.object(at: index)
                return WalkthroughPicker.Candidate(
                    id: asset.localIdentifier,
                    isLocal: PhotoLibraryService.isOriginalLocallyAvailable(asset: asset)
                )
            }
        }.value
    }
}

/// Chooses the walk-through videos. Pure.
enum WalkthroughPicker {
    struct Candidate: Equatable, Sendable {
        let id: String
        let isLocal: Bool
    }

    /// Local videos first (shuffled), then non-local ones (shuffled), up to
    /// `count`. Fewer candidates than `count` returns all of them.
    static func choose<R: RandomNumberGenerator>(_ c: [Candidate], count: Int = 3, using rng: inout R) -> [String] {
        let locals = c.filter { $0.isLocal }.shuffled(using: &rng)
        let remote = c.filter { !$0.isLocal }.shuffled(using: &rng)
        return Array((locals + remote).prefix(count).map(\.id))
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
        candidates: { await WalkthroughLibrary.candidates() },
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
/// size. Every player is silent (no audio track at all, see
/// `silentAsset(from:)`), muted, and loops.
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
    /// requested at this size.
    nonisolated static let posterPixelSize = CGSize(width: 918, height: 1539)
    /// Seconds each looping item buffers ahead.
    nonisolated static let forwardBuffer: TimeInterval = 2
    /// A cap near the card's pixel size. AVPlayerItem.h: it applies only
    /// to HTTP Live Streaming assets (an iCloud stream may be one); a
    /// local file still decodes at its own size.
    nonisolated static let maximumResolution = CGSize(width: 1539, height: 1539)

    /// Player engine work (create, play, pause, seek, loop off) runs here,
    /// never on the main actor, for the same engine-lock reason as the
    /// feed's `playerWorkQueue` (see `PlayerPageView.swift`).
    nonisolated static let workQueue = DispatchQueue(label: "com.cloudfull.walkthrough-player-work", qos: .userInitiated)

    private let source: WalkthroughMediaSource
    private let rank: @Sendable ([WalkthroughPicker.Candidate]) -> [String]

    private var loopers: [AVPlayerLooper?] = [nil, nil, nil]
    private var muteObservations: [[NSKeyValueObservation]] = [[], [], []]
    /// Every sampled id, best first. Spare ids replace a dead pick.
    private var pool: [String] = []
    private var used: Set<String> = []
    /// Slots that already used their one replacement.
    private var replaced: Set<Int> = []
    /// Slots whose replacement also failed. A restart does not retry them.
    private var deadSlots: Set<Int> = []
    private var loadTask: Task<Void, Never>?
    private var posterTasks: [Task<Void, Never>?] = [nil, nil, nil]
    private var binTask: Task<Void, Never>?
    /// The page `play(page:)` asked for, so a player that arrives late
    /// starts at once. nil after `pauseAll()`.
    private var activePage: Int?

    /// - Parameters:
    ///   - source: the PhotoKit calls (fakes in tests).
    ///   - rank: orders the sampled candidates, best first. The default is
    ///     `WalkthroughPicker.choose` over all of them (local first,
    ///     shuffled).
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
    /// restart) keeps the same videos and rebuilds only the players that
    /// `release(page:)` freed. A call while another runs waits for that
    /// one; it does not start a second load.
    func load() async {
        if let running = loadTask {
            await running.value
            return
        }
        let task = Task<Void, Never> { [weak self] in
            await self?.performLoad()
        }
        loadTask = task
        await task.value
        loadTask = nil
    }

    private func performLoad() async {
        if ids.isEmpty {
            let candidates = await source.candidates()
            guard ids.isEmpty else { return }
            pool = rank(candidates)
            ids = Array(pool.prefix(3))
            used = Set(ids)
            refreshBinBytes()
        }

        for i in ids.indices where posters[i] == nil {
            startPoster(slot: i)
        }

        // Players one after the other: one download at a time.
        for i in ids.indices {
            while players[i] == nil, !deadSlots.contains(i) {
                let id = ids[i]
                let built = await buildPlayer(for: id)
                guard ids.indices.contains(i), ids[i] == id else { break }
                if let built {
                    publish(built, slot: i)
                    break
                }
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
        posterTasks[i] = Task { [weak self] in
            for await image in stream {
                guard let self, self.ids.indices.contains(i), self.ids[i] == id else { return }
                self.posters[i] = image
            }
        }
    }

    private func publish(_ built: BuiltPlayer, slot i: Int) {
        loopers[i] = built.looper
        muteObservations[i] = built.observations
        players[i] = built.player
        if activePage == i {
            let player = built.player
            Self.workQueue.async { player.play() }
        }
    }

    /// Builds one silent looping player, or nil if the video cannot load.
    /// The PhotoKit request and the composition build run off the main
    /// actor; only the item's `asset` read and the new item's init (both
    /// main-actor API in the SDK) run here.
    private func buildPlayer(for id: String) async -> BuiltPlayer? {
        guard let item = await source.playerItem(id) else { return nil }
        let template: AVPlayerItem
        let needsTrackMute: Bool
        if let silent = await Self.silentAsset(from: item.asset) {
            template = AVPlayerItem(asset: silent)
            template.videoComposition = item.videoComposition
            needsTrackMute = false
        } else {
            template = item
            needsTrackMute = true
        }
        return await withCheckedContinuation { (continuation: CheckedContinuation<BuiltPlayer?, Never>) in
            Self.workQueue.async {
                let player = AVQueuePlayer()
                player.isMuted = true
                player.preventsDisplaySleepDuringVideoPlayback = false
                player.automaticallyWaitsToMinimizeStalling = true
                Self.configure(template)
                let looper = AVPlayerLooper(player: player, templateItem: template)
                var observations: [NSKeyValueObservation] = []
                for looped in looper.loopingPlayerItems {
                    Self.configure(looped)
                    if needsTrackMute { observations.append(Self.disableAudio(of: looped)) }
                }
                continuation.resume(returning: BuiltPlayer(player: player, looper: looper, observations: observations))
            }
        }
    }

    private nonisolated static func configure(_ item: AVPlayerItem) {
        item.preferredForwardBufferDuration = forwardBuffer
        item.preferredMaximumResolution = maximumResolution
    }

    /// Fallback when no video-only composition exists: turns off every
    /// audio track of the item as its tracks appear.
    private nonisolated static func disableAudio(of item: AVPlayerItem) -> NSKeyValueObservation {
        item.observe(\.tracks, options: [.initial, .new]) { observed, _ in
            for track in observed.tracks where track.assetTrack?.mediaType == .audio && track.isEnabled {
                track.isEnabled = false
            }
        }
    }

    /// A copy of the asset with no audio track, so the player has nothing
    /// that needs the audio session. The app's category is `.playback`
    /// (not mixable); a player with sound could stop the person's music.
    ///
    /// - A PhotoKit `AVComposition` (slow motion, time-lapse) is copied
    ///   whole, so its time mapping stays, and its audio tracks are
    ///   removed.
    /// - A local file gets a new composition with every track except
    ///   audio (same track id, time range, transform and natural size).
    ///   Non-video tracks (for example Cinematic metadata) stay, so an
    ///   edit's `videoComposition` still finds every track it names. The
    ///   format descriptions stay, so HDR stays.
    /// - The caller keeps the item's `videoComposition` (edits); the track
    ///   ids match.
    /// - Anything else (a stream, a load error) returns nil; the caller
    ///   then plays the original item with its audio tracks turned off.
    nonisolated static func silentAsset(from asset: AVAsset) async -> AVAsset? {
        do {
            let composition: AVMutableComposition
            if let source = asset as? AVComposition {
                guard let copy = source.mutableCopy() as? AVMutableComposition else { return nil }
                for track in copy.tracks(withMediaType: .audio) { copy.removeTrack(track) }
                composition = copy
            } else if let urlAsset = asset as? AVURLAsset, urlAsset.url.isFileURL {
                let kept = try await urlAsset.load(.tracks).filter { $0.mediaType != .audio }
                guard let first = kept.first(where: { $0.mediaType == .video }) else { return nil }
                composition = AVMutableComposition()
                for track in kept {
                    let (range, transform) = try await track.load(.timeRange, .preferredTransform)
                    guard let copy = composition.addMutableTrack(withMediaType: track.mediaType, preferredTrackID: track.trackID) else {
                        return nil
                    }
                    try copy.insertTimeRange(range, of: track, at: range.start)
                    copy.preferredTransform = transform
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

    /// Frees a page's player after it scrolled away.
    func release(page: Int) {
        guard players.indices.contains(page) else { return }
        let player = players[page]
        let looper = loopers[page]
        loopers[page] = nil
        muteObservations[page] = []
        players[page] = nil
        ready[page] = false
        if activePage == page { activePage = nil }
        Self.workQueue.async {
            player?.pause()
            looper?.disableLooping()
        }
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
    let observations: [NSKeyValueObservation]

    init(player: AVQueuePlayer, looper: AVPlayerLooper, observations: [NSKeyValueObservation]) {
        self.player = player
        self.looper = looper
        self.observations = observations
    }
}
