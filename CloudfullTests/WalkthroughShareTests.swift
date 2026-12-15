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

    @Test("The fallback stays armed until the sheet is really presented; it then fires and ends the active share")
    func fallbackArmedUntilPresented() {
        var p = WalkthroughShareProgress()
        p.begin()
        #expect(p.active && p.fallbackArmed)
        // A failed presentation: no completion, so the timer fires.
        let fired = p.fallbackFired()
        #expect(fired)
        #expect(!p.active, "a later background trip must pause the players")
        let again = p.fallbackFired()
        #expect(!again, "once")
    }

    @Test("A presented sheet disarms the fallback; the share result ends it")
    func presentedDisarms() {
        var p = WalkthroughShareProgress()
        p.begin()
        p.sheetPresented()
        let fired = p.fallbackFired()
        #expect(!fired)
        #expect(p.active)
        p.finished()
        #expect(!p.active && !p.fallbackArmed)
    }

    @Test("A result before the timer disarms it too")
    func resultDisarms() {
        var p = WalkthroughShareProgress()
        p.begin()
        p.finished()
        let fired = p.fallbackFired()
        #expect(!fired)
    }

    @Test("sheetDidPresent does nothing for a feed share")
    func feedSheetDidPresentIsNoOp() {
        let coordinator = ShareCoordinator()
        coordinator.sheetDidPresent()
        #expect(coordinator.probeState == .idle)
    }
}
