//
//  SizeProbeTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

#if DEBUG
import Testing
import Foundation
import Photos
@testable import Cloudfull

/// The DEBUG library measure: it runs only with its argument, and its numbers add up. A fake library.
@Suite("SizeProbeTests", .serialized)
@MainActor
struct SizeProbeTests {
    private struct FakeList: LibrarySampleList {
        let count: Int
        let size: Int64
        func sizes(at indexes: [Int]) -> [Int64?] { indexes.map { _ in size } }
    }

    private struct FakeSource: LibrarySizeSource {
        func list(_ group: LibrarySampleGroup) -> any LibrarySampleList {
            switch group {
            case .photos: return FakeList(count: 9000, size: 2)
            case .videos(let stratum): return FakeList(count: stratum == 0 ? 5200 : 10, size: 100)
            }
        }
    }

    private final class Lines: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [String] = []
        func add(_ line: String) { lock.withLock { stored.append(line) } }
        var all: [String] { lock.withLock { stored } }
    }

    @Test("It never runs without the argument, or without Photos access; with both it runs once")
    func gate() async {
        SizeProbe.started = false
        defer { SizeProbe.started = false }
        let lines = Lines()
        let start = { (status: PHAuthorizationStatus, arguments: [String]) in
            SizeProbe.startIfAsked(status, arguments: arguments, source: FakeSource(), sourceTypes: { ["types"] },
                                   log: { lines.add($0) })
        }
        #expect(start(.authorized, []) == nil)
        #expect(start(.denied, [SizeProbe.argument]) == nil)
        #expect(lines.all.isEmpty)
        let task = start(.authorized, [SizeProbe.argument])
        #expect(task != nil)
        #expect(start(.authorized, [SizeProbe.argument]) == nil)
        await task?.value
        let all = lines.all
        #expect(all.contains("counts photos=9000 videos=5230"))
        #expect(all.contains { $0.hasPrefix("progress videos=5000/5230 ") })
        #expect(all.contains("group=photos count=9000 reads=4000 good=4000 mean=2 sd=0 sum=8000 total=18000"))
        #expect(all.contains("total bytes=541000 photos=18000 videos=523000"))
        #expect(all.contains("sample photos=40 total=541000 photoBytes=18000"))
        #expect(all.contains("sample videosPerGroup=8 total=541000 videoBytes=523000"))
        #expect(all.contains { $0.hasPrefix("estimator bytes=541000 ") })
        #expect(all.last?.hasPrefix("done seconds=") == true)
    }

    @Test("Mean, standard deviation and sum of the good reads")
    func stats() {
        let s = SizeProbe.Stats([2, nil, 4, 0, 6])
        #expect(s.good == 3 && s.mean == 4 && s.sum == 12 && s.deviation == 2)
    }
}
#endif
