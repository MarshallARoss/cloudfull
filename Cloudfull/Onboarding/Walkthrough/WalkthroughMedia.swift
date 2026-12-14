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

/// The three videos of the walk-through: players, posters and the Bin
/// size. All players are muted and loop.
@MainActor
final class WalkthroughMedia: ObservableObject {
    @Published private(set) var ids: [String] = []
    @Published private(set) var players: [AVQueuePlayer?] = [nil, nil, nil]
    @Published private(set) var ready: [Bool] = [false, false, false]
    @Published private(set) var posters: [UIImage?] = [nil, nil, nil]
    @Published private(set) var binBytes: Int64 = 0

    private var loopers: [AVPlayerLooper?] = [nil, nil, nil]

    /// Chooses the videos on the first call. A later call (after a
    /// restart) keeps the same videos and rebuilds only the players that
    /// `release(page:)` freed.
    func load() async {
        if ids.isEmpty {
            let candidates = await WalkthroughLibrary.candidates()
            var rng = SystemRandomNumberGenerator()
            ids = WalkthroughPicker.choose(candidates, count: 3, using: &rng)
        }
        let chosen = ids
        let service = PhotoLibraryService.shared

        // Players one after the other, so the feed's own preroll is not
        // competing with three parallel loads.
        for (i, id) in chosen.enumerated() {
            if Task.isCancelled { return }
            guard players[i] == nil else { continue }
            if let item = await service.playerItem(for: id) {
                let player = AVQueuePlayer()
                player.isMuted = true
                player.preventsDisplaySleepDuringVideoPlayback = false
                loopers[i] = AVPlayerLooper(player: player, templateItem: item)
                players[i] = player
            }
            if posters[i] == nil {
                posters[i] = await service.thumbnail(for: id, side: 600)
            }
        }

        let firstTwo = Array(chosen.prefix(2))
        binBytes = await Task.detached(priority: .utility) {
            firstTwo.reduce(Int64(0)) { sum, id in
                guard let asset = PhotoLibraryService.fetchAsset(id) else { return sum }
                return sum + PhotoLibraryService.assetSize(for: asset).bytes
            }
        }.value
    }

    /// Sets one page's `isReadyForDisplay` (from `PlayerLayerView`).
    func setReady(_ isReady: Bool, page: Int) {
        guard ready.indices.contains(page), ready[page] != isReady else { return }
        ready[page] = isReady
    }

    /// Plays only this page and pauses the others.
    func play(page: Int) {
        for (i, player) in players.enumerated() {
            if i == page { player?.play() } else { player?.pause() }
        }
    }

    /// Frees a page's player after it scrolled away.
    func release(page: Int) {
        guard players.indices.contains(page) else { return }
        players[page]?.pause()
        loopers[page]?.disableLooping()
        loopers[page] = nil
        players[page] = nil
        ready[page] = false
    }

    func pauseAll() {
        for player in players { player?.pause() }
    }

    /// Seeks every player to the start.
    func reset() {
        for player in players { player?.seek(to: .zero) }
    }
}
