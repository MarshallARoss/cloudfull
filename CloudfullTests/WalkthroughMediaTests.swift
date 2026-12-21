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
import CoreMedia
import UIKit
@testable import Cloudfull

/// A thread-safe log of the fake PhotoKit calls, in call order. A test
/// can wait until the log matches a condition.
private final class CallLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String] = []
    private var waiters: [(condition: ([String]) -> Bool, continuation: CheckedContinuation<Void, Never>)] = []

    func add(_ entry: String) {
        lock.lock()
        entries.append(entry)
        let snapshot = entries
        var due: [CheckedContinuation<Void, Never>] = []
        waiters.removeAll { waiter in
            guard waiter.condition(snapshot) else { return false }
            due.append(waiter.continuation)
            return true
        }
        lock.unlock()
        for continuation in due { continuation.resume() }
    }

    var all: [String] {
        lock.lock(); defer { lock.unlock() }
        return entries
    }

    func count(_ entry: String) -> Int { all.filter { $0 == entry }.count }

    /// Returns once `condition` holds for the log.
    func wait(until condition: @escaping ([String]) -> Bool) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if condition(entries) {
                lock.unlock()
                continuation.resume()
                return
            }
            waiters.append((condition, continuation))
            lock.unlock()
        }
    }
}

/// A gate the test opens. A fake call that waits on it does not return
/// before `open()`.
private final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if isOpen {
                lock.unlock()
                continuation.resume()
                return
            }
            waiting.append(continuation)
            lock.unlock()
        }
    }

    func open() {
        lock.lock()
        isOpen = true
        let due = waiting
        waiting = []
        lock.unlock()
        for continuation in due { continuation.resume() }
    }
}

/// A small real movie: one enabled video track, one DISABLED video track
/// and one audio track. Written once per test run.
private enum TestMovie {
    static let url = FileManager.default.temporaryDirectory.appendingPathComponent("walkthrough-media-test.mov")

    /// Writes the movie on the first call only.
    private actor Once {
        var written = false
        func make() async throws {
            guard !written else { return }
            try await TestMovie.write()
            written = true
        }
    }
    private static let once = Once()

    static func make() async throws -> URL {
        try await once.make()
        return url
    }

    fileprivate static func write() async throws {
        let tempURL = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".mov")
        let writer = try AVAssetWriter(outputURL: tempURL, fileType: .mov)
        let side = 64
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: side,
            AVVideoHeightKey: side,
        ]
        let bufferAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: side,
            kCVPixelBufferHeightKey as String: side,
        ]
        let main = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let aux = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        aux.marksOutputTrackAsEnabled = false
        let mainAdaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: main, sourcePixelBufferAttributes: bufferAttributes)
        let auxAdaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: aux, sourcePixelBufferAttributes: bufferAttributes)

        var asbd = AudioStreamBasicDescription(
            mSampleRate: 44_100, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2,
            mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0
        )
        var audioFormat: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil,
                                       magicCookieSize: 0, magicCookie: nil, extensions: nil,
                                       formatDescriptionOut: &audioFormat)
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: audioFormat)
        for input in [main, aux, audio] {
            input.expectsMediaDataInRealTime = false
            writer.add(input)
        }
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)

        // Audio: 0.5 s of silence in one buffer.
        let frames = 22_050
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: frames * 2,
                                           blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
                                           dataLength: frames * 2, flags: kCMBlockBufferAssureMemoryNowFlag,
                                           blockBufferOut: &block)
        if let block { CMBlockBufferFillDataBytes(with: 0, blockBuffer: block, offsetIntoDestination: 0, dataLength: frames * 2) }
        var audioBuffer: CMSampleBuffer?
        if let block, let audioFormat {
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(
                allocator: nil, dataBuffer: block, formatDescription: audioFormat,
                sampleCount: frames, presentationTimeStamp: .zero,
                packetDescriptions: nil, sampleBufferOut: &audioBuffer)
        }
        var audioPending = audioBuffer

        func frame(_ adaptor: AVAssetWriterInputPixelBufferAdaptor) -> CVPixelBuffer? {
            guard let pool = adaptor.pixelBufferPool else { return nil }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            return buffer
        }

        // Round robin, so no input waits on another for interleaving.
        var next = [0, 0]
        let count = 10
        var spins = 0
        while next[0] < count || next[1] < count || audioPending != nil {
            var progressed = false
            if let pending = audioPending, audio.isReadyForMoreMediaData {
                audio.append(pending)
                audioPending = nil
                audio.markAsFinished()
                progressed = true
            }
            for (index, (input, adaptor)) in [(main, mainAdaptor), (aux, auxAdaptor)].enumerated() where next[index] < count {
                guard input.isReadyForMoreMediaData, let buffer = frame(adaptor) else { continue }
                adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(next[index]), timescale: 20))
                next[index] += 1
                if next[index] == count { input.markAsFinished() }
                progressed = true
            }
            if !progressed {
                spins += 1
                if spins > 1000 { throw CocoaError(.fileWriteUnknown) }
                try await Task.sleep(nanoseconds: 5_000_000)
            }
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: tempURL, to: url)
    }
}

/// Fake PhotoKit calls.
/// - `dead`: no player item.
/// - `streams`: an item whose asset is a stream (no silent copy).
/// - `gates`: the item for that id waits for the gate.
/// Every other id plays `TestMovie`.
private func fakeSource(
    candidates: [WalkthroughPicker.Candidate],
    dead: Set<String> = [],
    streams: Set<String> = [],
    gates: [String: Gate] = [:],
    movie: URL,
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
            if let gate = gates[id] { await gate.wait() }
            log.add("item-end:" + id)
            if dead.contains(id) { return nil }
            let url = streams.contains(id) ? URL(string: "https://example.invalid/\(id).m3u8")! : movie
            return await MainActor.run { AVPlayerItem(url: url) }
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
@Suite("WalkthroughMediaTests", .serialized)
struct WalkthroughMediaTests {

    @Test("Posters and the Bin size start before the first player item returns")
    func postersFirst() async throws {
        let movie = try await TestMovie.make()
        let log = CallLog()
        let gate = Gate()
        let media = WalkthroughMedia(
            source: fakeSource(candidates: threeLocal, gates: ["a": gate], movie: movie, log: log),
            rank: identityRank
        )
        let loading = Task { await media.load() }
        // Item a cannot return before the gate opens, so this wait proves
        // the order without timing.
        await log.wait { entries in
            entries.contains("bytes:a,b") && ["a", "b", "c"].allSatisfy { entries.contains("poster:" + $0) }
        }
        #expect(!log.all.contains { $0.hasPrefix("item-end:") })
        #expect(log.all.contains("item-start:a"))
        gate.open()
        await loading.value

        #expect(media.ids == ["a", "b", "c"])
        #expect(media.binBytes == 2_000_000)
        #expect(media.posters.allSatisfy { $0 != nil })
        #expect(media.players.allSatisfy { $0 != nil })
    }

    @Test("A load that settles with no candidates is settledEmpty (the walk-through then skips at once); with videos it is not")
    func settledEmptyRule() async throws {
        let movie = try await TestMovie.make()
        let empty = WalkthroughMedia(source: fakeSource(candidates: [], movie: movie, log: CallLog()), rank: identityRank)
        #expect(!empty.settledEmpty, "before the load nothing is settled")
        await empty.load()
        #expect(empty.settledEmpty)
        let full = WalkthroughMedia(source: fakeSource(candidates: threeLocal, movie: movie, log: CallLog()), rank: identityRank)
        await full.load()
        #expect(!full.settledEmpty)
    }

    @Test("Player items load one after the other")
    func itemsSerial() async throws {
        let movie = try await TestMovie.make()
        let log = CallLog()
        let media = WalkthroughMedia(source: fakeSource(candidates: threeLocal, movie: movie, log: log), rank: identityRank)
        await media.load()
        let items = log.all.filter { $0.hasPrefix("item-") }
        #expect(items == [
            "item-start:a", "item-end:a",
            "item-start:b", "item-end:b",
            "item-start:c", "item-end:c",
        ])
    }

    @Test("A second load() while the first runs joins it")
    func secondLoadJoins() async throws {
        let movie = try await TestMovie.make()
        let log = CallLog()
        let media = WalkthroughMedia(source: fakeSource(candidates: threeLocal, movie: movie, log: log), rank: identityRank)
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

    @Test("A dead pick is replaced by the next unused candidate, once")
    func deadPickReplaced() async throws {
        let movie = try await TestMovie.make()
        let log = CallLog()
        let candidates: [WalkthroughPicker.Candidate] = [
            .init(id: "a", isLocal: true),
            .init(id: "dead", isLocal: true),
            .init(id: "b", isLocal: true),
            .init(id: "spare", isLocal: true),
            .init(id: "remote", isLocal: false),
        ]
        let media = WalkthroughMedia(
            source: fakeSource(candidates: candidates, dead: ["dead"], movie: movie, log: log),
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
    func deadSlotGivesUp() async throws {
        let movie = try await TestMovie.make()
        let log = CallLog()
        let candidates: [WalkthroughPicker.Candidate] = [
            .init(id: "a", isLocal: true),
            .init(id: "b", isLocal: true),
            .init(id: "dead1", isLocal: true),
            .init(id: "dead2", isLocal: false),
        ]
        let media = WalkthroughMedia(
            source: fakeSource(candidates: candidates, dead: ["dead1", "dead2"], movie: movie, log: log),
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

    @Test("A stream gets a (muted) player like any video: the slot is not replaced and not rebuilt")
    func streamGetsAPlayer() async throws {
        let movie = try await TestMovie.make()
        let log = CallLog()
        let candidates = threeLocal + [.init(id: "spare", isLocal: true)]
        let media = WalkthroughMedia(
            source: fakeSource(candidates: candidates, streams: ["b"], movie: movie, log: log),
            rank: identityRank
        )
        await media.load()
        #expect(media.players.allSatisfy { $0 != nil })
        #expect(media.players[1]?.isMuted == true)
        #expect(media.ids == ["a", "b", "c"])
        #expect(log.count("item-start:spare") == 0)

        await media.load()
        #expect(log.count("item-start:b") == 1)
        #expect(media.players[1] != nil)
    }

    @Test("A restart while slot 3 loads rebuilds the slot that was released")
    func restartWhileLoading() async throws {
        let movie = try await TestMovie.make()
        let log = CallLog()
        let gate = Gate()
        let media = WalkthroughMedia(
            source: fakeSource(candidates: threeLocal, gates: ["c": gate], movie: movie, log: log),
            rank: identityRank
        )
        let first = Task { await media.load() }
        await log.wait { $0.contains("item-start:c") }
        #expect(media.players[0] != nil)
        media.release(page: 0)
        #expect(media.players[0] == nil)

        let second = Task { await media.load() }
        gate.open()
        await first.value
        await second.value

        #expect(media.players.allSatisfy { $0 != nil })
        #expect(log.count("item-start:a") == 2)
        #expect(log.count("item-start:c") == 1)
    }

    @Test("A restart's reset() clears the released set: load() rebuilds slot 1 while slot 3 still loads")
    func resetClearsReleased() async throws {
        let movie = try await TestMovie.make()
        let log = CallLog()
        let gate = Gate()
        let media = WalkthroughMedia(
            source: fakeSource(candidates: threeLocal, gates: ["c": gate], movie: movie, log: log),
            rank: identityRank
        )
        let first = Task { await media.load() }
        await log.wait { $0.contains("item-start:c") }
        media.release(page: 0)
        #expect(media.players[0] == nil)

        media.reset()
        let second = Task { await media.load() }
        gate.open()
        await first.value
        await second.value

        #expect(media.players[0] != nil, "the released slot is rebuilt")
        #expect(log.count("item-start:a") == 2)
    }

    @Test("A player that arrives after its page was released is dropped")
    func releaseDuringBuild() async throws {
        let movie = try await TestMovie.make()
        let log = CallLog()
        let gate = Gate()
        let media = WalkthroughMedia(
            source: fakeSource(candidates: threeLocal, gates: ["a": gate], movie: movie, log: log),
            rank: identityRank
        )
        let loading = Task { await media.load() }
        await log.wait { $0.contains("item-start:a") }
        media.release(page: 0)
        gate.open()
        await loading.value

        #expect(media.players[0] == nil)
        #expect(media.ready[0] == false)
        #expect(media.players[1] != nil && media.players[2] != nil)
        #expect(log.count("item-start:a") == 1)

        // A restart builds it again.
        await media.load()
        #expect(media.players[0] != nil)
        #expect(log.count("item-start:a") == 2)
    }

    @Test("Cancelling the caller calls cancelAndRelease: the load stops, every player is freed, nothing is marked dead")
    func cancelStopsAndFrees() async throws {
        let movie = try await TestMovie.make()
        let log = CallLog()
        let gate = Gate()
        let media = WalkthroughMedia(
            source: fakeSource(candidates: threeLocal, gates: ["b": gate], movie: movie, log: log),
            rank: identityRank
        )
        let loading = Task { await media.load() }
        await log.wait { $0.contains("item-start:b") }
        #expect(media.players[0] != nil)

        loading.cancel()
        // The cancel handler hops to the main actor; let it run.
        var spins = 0
        while media.players[0] != nil, spins < 10_000 {
            await Task.yield()
            spins += 1
        }
        #expect(media.players[0] == nil)
        gate.open()
        await loading.value

        #expect(media.players.allSatisfy { $0 == nil })
        #expect(media.ready.allSatisfy { !$0 })
        #expect(log.count("item-start:c") == 0)
        #expect(media.ids == ["a", "b", "c"])

        // A later load builds everything again with the same videos.
        await media.load()
        #expect(media.players.allSatisfy { $0 != nil })
        #expect(log.count("candidates") == 1)
        #expect(log.count("item-start:b") == 2)
    }

    /// Returns after every block queued on the work queue before it ran.
    private func drainWorkQueue() async {
        for _ in 0..<2 {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                WalkthroughMedia.workQueue.async { continuation.resume() }
            }
        }
    }

    @Test("cancelAndRelease while slot 3 waits: no further player, no player left alive")
    func cancelAndReleaseDuringSlotThree() async throws {
        let movie = try await TestMovie.make()
        let log = CallLog()
        let gate = Gate()
        let media = WalkthroughMedia(
            source: fakeSource(candidates: threeLocal, gates: ["c": gate], movie: movie, log: log),
            rank: identityRank
        )
        let loading = Task { await media.load() }
        await log.wait { $0.contains("item-start:c") }
        weak let first = media.players[0]
        weak let second = media.players[1]
        #expect(first != nil && second != nil)

        media.cancelAndRelease()
        #expect(media.players.allSatisfy { $0 == nil })
        gate.open()
        await loading.value
        await drainWorkQueue()

        #expect(media.players.allSatisfy { $0 == nil })
        #expect(media.ready.allSatisfy { !$0 })
        #expect(log.count("item-start:c") == 1)
        #expect(first == nil, "player 1 still alive")
        #expect(second == nil, "player 2 still alive")
    }

    @Test("load() after cancelAndRelease builds everything again")
    func loadAfterCancelAndRelease() async throws {
        let movie = try await TestMovie.make()
        let log = CallLog()
        let media = WalkthroughMedia(source: fakeSource(candidates: threeLocal, movie: movie, log: log), rank: identityRank)
        await media.load()
        media.cancelAndRelease()
        #expect(media.players.allSatisfy { $0 == nil })

        await media.load()
        #expect(media.players.allSatisfy { $0 != nil })
        #expect(media.ids == ["a", "b", "c"])
        #expect(log.count("candidates") == 1)
        for id in ["a", "b", "c"] { #expect(log.count("item-start:" + id) == 2) }
    }

    @Test("An old cancelled load that ends late does not clear the newer load")
    func oldTaskKeepsNewerTask() async throws {
        let movie = try await TestMovie.make()
        let log = CallLog()
        let gateB = Gate()
        let gateC = Gate()
        let media = WalkthroughMedia(
            source: fakeSource(candidates: threeLocal, gates: ["b": gateB, "c": gateC], movie: movie, log: log),
            rank: identityRank
        )
        // Old load: waits in item b.
        let old = Task { await media.load() }
        await log.wait { $0.contains("item-start:b") }
        media.cancelAndRelease()

        // New load: rebuilds a, then also waits in item b.
        let newer = Task { await media.load() }
        await log.wait { $0.filter { $0 == "item-start:b" }.count == 2 }

        // Both b requests return; the old task ends while the new one
        // goes on to wait in item c.
        gateB.open()
        await old.value
        await log.wait { $0.contains("item-start:c") }

        // A third call must join the new load, not start a second pass.
        let third = Task { await media.load() }
        await Task.yield()
        gateC.open()
        await newer.value
        await third.value

        #expect(log.count("item-start:c") == 1)
        #expect(log.count("item-start:a") == 2)
        #expect(media.players.allSatisfy { $0 != nil })
    }

    @Test("Every player is muted and its items buffer only a little")
    func playerSettings() async throws {
        let movie = try await TestMovie.make()
        let log = CallLog()
        let media = WalkthroughMedia(source: fakeSource(candidates: threeLocal, movie: movie, log: log), rank: identityRank)
        await media.load()
        for player in media.players {
            #expect(player?.isMuted == true)
            #expect(player?.automaticallyWaitsToMinimizeStalling == true)
            #expect(player?.preventsDisplaySleepDuringVideoPlayback == false)
            for item in player?.items() ?? [] {
                #expect(item.preferredForwardBufferDuration == WalkthroughMedia.forwardBuffer)
                #expect(item.asset is AVComposition)
            }
        }
    }

    @Test("A local file: only its enabled video track is copied, no audio, no disabled track")
    func silentLocalFile() async throws {
        let movie = try await TestMovie.make()
        let source = AVURLAsset(url: movie)
        let tracks = try await source.load(.tracks)
        #expect(tracks.filter { $0.mediaType == .video }.count == 2)
        #expect(tracks.filter { $0.mediaType == .audio }.count == 1)
        var enabledID: CMPersistentTrackID?
        for track in tracks where track.mediaType == .video {
            if try await track.load(.isEnabled) { enabledID = track.trackID }
        }
        let expectedID = try #require(enabledID)

        let result = await WalkthroughMedia.silentAsset(from: source)
        let silent = try #require(result as? AVComposition)
        #expect(silent.tracks(withMediaType: .audio).isEmpty)
        let video = silent.tracks(withMediaType: .video)
        #expect(video.count == 1)
        #expect(video.first?.trackID == expectedID)
        #expect(video.first?.isEnabled == true)
        #expect(silent.tracks.count == 1)
    }

    @Test("A track an edit needs is copied with its own disabled state")
    func silentKeepsRequiredTrack() async throws {
        let movie = try await TestMovie.make()
        let source = AVURLAsset(url: movie)
        var disabledID: CMPersistentTrackID?
        for track in try await source.load(.tracks) where track.mediaType == .video {
            if try await !track.load(.isEnabled) { disabledID = track.trackID }
        }
        let auxID = try #require(disabledID)
        let result = await WalkthroughMedia.silentAsset(from: source, requiredTrackIDs: [auxID])
        let silent = try #require(result as? AVComposition)
        #expect(silent.tracks(withMediaType: .video).count == 2)
        #expect(silent.track(withTrackID: auxID)?.isEnabled == false)
        #expect(silent.tracks(withMediaType: .audio).isEmpty)
    }

    @Test("A file that cannot load, or a stream, gives no silent copy")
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

    @Test("Posters are cut down to the card shape, centred, never scaled up")
    func posterFit() {
        let card = WalkthroughMedia.posterPixelSize
        func image(_ w: CGFloat, _ h: CGFloat) -> UIImage {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format).image { _ in }
        }
        // Landscape aspect fill: 2736 x 1539 becomes the card size.
        let landscape = WalkthroughPoster.fitted(image(2736, 1539), to: card)
        #expect(landscape.size.width * landscape.scale == 918)
        #expect(landscape.size.height * landscape.scale == 1539)
        // A small frame keeps its pixels and gets the card's shape.
        let small = WalkthroughPoster.fitted(image(320, 180), to: card)
        let w = small.size.width * small.scale, h = small.size.height * small.scale
        #expect(h == 180)
        #expect(abs(w / h - card.width / card.height) < 0.01)
        // An image already at the card size is returned as it is.
        let exact = image(918, 1539)
        #expect(WalkthroughPoster.fitted(exact, to: card) === exact)
    }

    // The mutable composition classes are deprecated in iOS 26; marking
    // the test deprecated keeps the build free of warnings. The app code
    // only reads compositions PhotoKit made.
    @available(iOS, deprecated: 26.0)
    @Test("Edit track ids are read from the video composition")
    func requiredTrackIDsRead() {
        #expect(WalkthroughMedia.requiredTrackIDs(of: nil).isEmpty)
        let layer = AVMutableVideoCompositionLayerInstruction()
        layer.trackID = 7
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1))
        instruction.layerInstructions = [layer]
        let composition = AVMutableVideoComposition()
        composition.instructions = [instruction]
        #expect(WalkthroughMedia.requiredTrackIDs(of: composition).contains(7))
    }
}
