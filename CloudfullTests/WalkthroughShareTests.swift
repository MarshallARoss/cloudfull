//
//  WalkthroughShareTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The walk-through's one real share must not touch the feed's share keys.
@MainActor
@Suite("WalkthroughShareTests")
struct WalkthroughShareTests {

    private func shareKeys() -> [String: Int] {
        Usage.shared.current.counts.filter { key, _ in
            key.hasPrefix("shareSheetOpened") || key.hasPrefix("shareTarget") || key.hasPrefix("shareKind")
                || key.hasPrefix("shareFailed") || key.hasSuffix(".share")
        }
    }

    @Test("A video that is gone ends the walk-through share with no target and counts no share key")
    func missingAssetCountsNothing() {
        let before = shareKeys()
        let coordinator = ShareCoordinator()
        var opened = 0
        var results: [Usage.ShareTarget?] = []
        coordinator.beginWalkthroughShare(
            assetID: "no-such-asset-id",
            handlers: .init(opened: { opened += 1 }, finished: { results.append($0) }))
        #expect(opened == 0)
        #expect(results.count == 1)
        #expect(results.first == .some(nil))
        #expect(coordinator.probeState == .idle)
        #expect(shareKeys() == before)
    }

    @Test("The feed's share still counts its keys: a missing video counts the sheet and kind, as before")
    func feedShareStillCounts() {
        let before = shareKeys()
        let coordinator = ShareCoordinator()
        coordinator.beginShare(assetID: "no-such-asset-id")
        let after = shareKeys()
        #expect(after != before)
        #expect(after.keys.contains { $0.hasPrefix("shareSheetOpened") })
        #expect(after.keys.contains { $0.hasPrefix("shareKind") })
    }

    @Test("A walk-through share target maps the same families as the feed, cancelled included")
    func targets() {
        let album = "album.type"
        #expect(Usage.shareTarget(for: nil, albumType: album) == .cancelled)
        #expect(Usage.shareTarget(for: "com.apple.UIKit.activity.Message", albumType: album) == .messages)
        #expect(Usage.shareTarget(for: "com.burbn.instagram.shareextension", albumType: album) == .instagram)
    }

    @Test("sheetDidPresent does nothing for a feed share")
    func feedSheetDidPresentIsNoOp() {
        let coordinator = ShareCoordinator()
        coordinator.sheetDidPresent()
        #expect(coordinator.probeState == .idle)
    }
}
