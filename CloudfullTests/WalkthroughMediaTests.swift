//
//  WalkthroughMediaTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
import AVFoundation
import UIKit
@testable import Cloudfull

/// A thread-safe log of the fake PhotoKit calls, in call order.
private final class CallLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String] = []

    func add(_ entry: String) {
        lock.lock(); entries.append(entry); lock.unlock()
    }

    var all: [String] {
        lock.lock(); defer { lock.unlock() }
        return entries
    }

    func count(_ entry: String) -> Int { all.filter { $0 == entry }.count }
}

/// Fake PhotoKit calls. `dead` ids return no player item. Each item
/// takes `itemDelay` to arrive.
private func fakeSource(
    candidates: [WalkthroughPicker.Candidate],
    dead: Set<String> = [],
    itemDelay: UInt64 = 150_000_000,
    log: CallLog
) -> WalkthroughMediaSource {
    WalkthroughMediaSource(
        candidates: {
            log.add("candidates")
            return candidates
        },
        binBytes: { ids in
            log.add("bytes:" + ids.joined(separator: ","))
            return Int64(ids.count) * 1_000_000
        },
        poster: { id, _ in
            log.add("poster:" + id)
            return AsyncStream { continuation in
                let image = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { _ in }
                continuation.yield(image)
                continuation.finish()
            }
        },
        playerItem: { id in
            log.add("item-start:" + id)
            try? await Task.sleep(nanoseconds: itemDelay)
            log.add("item-end:" + id)
            if dead.contains(id) { return nil }
            // No real file: the video-only copy fails and the loader falls
            // back to this item, which is enough to build a player.
            return AVPlayerItem(url: URL(fileURLWithPath: "/nonexistent/\(id).mov"))
        }
    )
}

private let threeLocal: [WalkthroughPicker.Candidate] = [
    .init(id: "a", isLocal: true),
    .init(id: "b", isLocal: true),
    .init(id: "c", isLocal: true),
]

/// Keeps the candidates in the given order.
private let identityRank: @Sendable ([WalkthroughPicker.Candidate]) -> [String] = { $0.map(\.id) }

@MainActor
@Suite("WalkthroughMediaTests")
struct WalkthroughMediaTests {

    @Test("Posters and the Bin size start before any player item arrives")
    func postersFirst() async {
        let log = CallLog()
        let media = WalkthroughMedia(source: fakeSource(candidates: threeLocal, log: log), rank: identityRank)
        await media.load()

        let entries = log.all
        let firstItemEnd = entries.firstIndex { $0.hasPrefix("item-end:") }
        #expect(firstItemEnd != nil)
        let end = firstItemEnd ?? 0
        for id in ["a", "b", "c"] {
            let poster = entries.firstIndex(of: "poster:" + id)
            #expect(poster != nil && poster! < end, "poster \(id) in \(entries)")
        }
        let bytes = entries.firstIndex(of: "bytes:a,b")
        #expect(bytes != nil && bytes! < end, "bytes in \(entries)")

        #expect(media.ids == ["a", "b", "c"])
        #expect(media.binBytes == 2_000_000)
        #expect(media.posters.allSatisfy { $0 != nil })
        #expect(media.players.allSatisfy { $0 != nil })
    }

    @Test("Player items load one after the other")
    func itemsSerial() async {
        let log = CallLog()
        let media = WalkthroughMedia(source: fakeSource(candidates: threeLocal, log: log), rank: identityRank)
        await media.load()
        let items = log.all.filter { $0.hasPrefix("item-") }
        #expect(items == [
            "item-start:a", "item-end:a",
            "item-start:b", "item-end:b",
            "item-start:c", "item-end:c",
        ])
    }

    @Test("A second load() while the first runs joins it")
    func secondLoadJoins() async {
        let log = CallLog()
        let media = WalkthroughMedia(source: fakeSource(candidates: threeLocal, log: log), rank: identityRank)
        async let first: Void = media.load()
        async let second: Void = media.load()
        _ = await (first, second)

        #expect(log.count("candidates") == 1)
        for id in ["a", "b", "c"] {
            #expect(log.count("item-start:" + id) == 1, "item \(id) in \(log.all)")
            #expect(log.count("poster:" + id) == 1, "poster \(id) in \(log.all)")
        }
        #expect(media.players.allSatisfy { $0 != nil })
    }

    @Test("A dead pick is replaced by the next unused candidate, local first, once")
    func deadPickReplaced() async {
        let log = CallLog()
        let candidates: [WalkthroughPicker.Candidate] = [
            .init(id: "a", isLocal: true),
            .init(id: "dead", isLocal: true),
            .init(id: "b", isLocal: true),
            .init(id: "spare", isLocal: true),
            .init(id: "remote", isLocal: false),
        ]
        // The live rank: local first. A fixed order keeps the test exact.
        let media = WalkthroughMedia(
            source: fakeSource(candidates: candidates, dead: ["dead"], itemDelay: 10_000_000, log: log),
            rank: identityRank
        )
        await media.load()

        #expect(media.ids == ["a", "spare", "b"])
        #expect(media.players.allSatisfy { $0 != nil })
        #expect(media.posters.allSatisfy { $0 != nil })
        #expect(log.count("poster:spare") == 1)
        // Slot 1 is in the Bin, so the Bin size is read again.
        #expect(log.all.contains("bytes:a,spare"))
        #expect(media.binBytes == 2_000_000)

        // A restart does not try the dead id again.
        media.release(page: 1)
        await media.load()
        #expect(log.count("item-start:dead") == 1)
        #expect(log.count("item-start:spare") == 2)
        #expect(media.ids == ["a", "spare", "b"])
    }

    @Test("A slot whose replacement also fails is not retried on restart")
    func deadSlotGivesUp() async {
        let log = CallLog()
        let candidates: [WalkthroughPicker.Candidate] = [
            .init(id: "a", isLocal: true),
            .init(id: "b", isLocal: true),
            .init(id: "dead1", isLocal: true),
            .init(id: "dead2", isLocal: false),
        ]
        let media = WalkthroughMedia(
            source: fakeSource(candidates: candidates, dead: ["dead1", "dead2"], itemDelay: 10_000_000, log: log),
            rank: identityRank
        )
        await media.load()
        #expect(media.ids == ["a", "b", "dead2"])
        #expect(media.players[2] == nil)
        #expect(log.count("item-start:dead1") == 1)
        #expect(log.count("item-start:dead2") == 1)

        await media.load()
        #expect(log.count("item-start:dead1") == 1)
        #expect(log.count("item-start:dead2") == 1)
    }

    @Test("Every player is muted and its items buffer only a little")
    func playerSettings() async {
        let log = CallLog()
        let media = WalkthroughMedia(source: fakeSource(candidates: threeLocal, itemDelay: 1_000_000, log: log), rank: identityRank)
        await media.load()
        for player in media.players {
            #expect(player?.isMuted == true)
            #expect(player?.automaticallyWaitsToMinimizeStalling == true)
            #expect(player?.preventsDisplaySleepDuringVideoPlayback == false)
            for item in player?.items() ?? [] {
                #expect(item.preferredForwardBufferDuration == WalkthroughMedia.forwardBuffer)
            }
        }
    }

    @Test("A file that cannot load gives no silent copy (the caller falls back)")
    func silentFallback() async {
        let missing = AVURLAsset(url: URL(fileURLWithPath: "/nonexistent/x.mov"))
        #expect(await WalkthroughMedia.silentAsset(from: missing) == nil)
        let stream = AVURLAsset(url: URL(string: "https://example.invalid/x.m3u8")!)
        #expect(await WalkthroughMedia.silentAsset(from: stream) == nil)
    }

    @Test("A slow-motion style composition loses its audio track and keeps its video")
    func silentComposition() async throws {
        let composition = AVMutableComposition()
        _ = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        _ = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        let result = await WalkthroughMedia.silentAsset(from: composition)
        let asset = try #require(result as? AVComposition)
        #expect(asset.tracks(withMediaType: .audio).isEmpty)
        #expect(asset.tracks(withMediaType: .video).count == 1)
        // The source is not changed.
        #expect(composition.tracks(withMediaType: .audio).count == 1)
    }
}
