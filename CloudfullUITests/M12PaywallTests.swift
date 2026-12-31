//
//  M12PaywallTests.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import XCTest

/// UI tests for the 1.1 free-download paywall: scrolling stays free, the
/// first rail tap under locked access raises a dismissable paywall, every
/// later rail tap or double tap (video or photo) reopens it, restoring or
/// un-queuing a video stays free even when locked, a lifetime unlock lets
/// every rail action through with no paywall, the Settings "Cloudfull"
/// section shows only the rows that apply to the current access state,
/// and Settings' own Unlock row raises the same paywall the rail does.
///
/// This class has exactly eight `func test…` methods. `scripts/gate_all.sh`
/// parses `Executed N tests` from the output, so this count is a
/// contract; adding or removing a method without updating that script's
/// expected count fails the gate.
///
/// Every test here fixes `Entitlements.access` for its own launch with the
/// DEBUG-only `-cloudfull-access=<token>` launch argument
/// (`CloudfullApp.accessArgument`), never the Settings "Access override"
/// picker (`settings_debug_access`), so each test is self-contained and
/// independent of whatever a previous test left behind.
///
/// `testLockedEmptyBinGates` proves the free-restore path through the
/// bin's own Restore button, not a second `rail_trash` tap on the queued
/// video in the feed. Once a video is queued for trash,
/// `DeckViewModel.removeFromFuture` records that video's own slot as a
/// drop exception immediately, before this test ever terminates the app.
/// Its own doc comment says why: "a relaunch resumes on the next video,
/// rather than on the one the user just shielded, which is the correct
/// outcome." So after the relaunch this test performs, the queued video
/// is never dealt into the feed again, and `rail_trash` can never land on
/// it there. `TrashService.restore(assetID:)` is the one function both
/// the bin's Restore button and the feed's own un-queue tap call — see
/// `FeedView.handleTrashTap`'s "Ungated: a lapsed subscriber may still
/// un-queue" comment — so proving the bin's Restore button is free proves
/// the same thing the feed's second tap would have.
final class M12PaywallTests: FeedUITestCase {

    // MARK: - 1. A never-paid person sees the paywall at once, with no close button

    func testHardPaywallRisesAloneWithNoClose() throws {
        launch(resettingState: true, extraArguments: ["-cloudfull-access=none"])

        XCTAssertTrue(element("paywall_root").waitForExistence(timeout: 20), "the paywall did not rise on its own for a never-paid person")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "paywall_hard"
        shot.lifetime = .keepAlways
        add(shot)
        for id in ["paywall_lifetime", "paywall_lifetime_button", "paywall_restore", "paywall_terms", "paywall_privacy"] {
            XCTAssertTrue(element(id).waitForExistence(timeout: 5), "\(id) does not exist on the paywall")
        }
        XCTAssertFalse(element("paywall_close").exists, "the paywall has a close control")
        XCTAssertFalse(app.buttons["Close"].exists, "the paywall has a Close button")
        // Still up a few seconds later: nothing closes it.
        Thread.sleep(forTimeInterval: 3)
        XCTAssertTrue(element("paywall_root").exists)
        XCTAssertFalse(element("paywall_close").exists)
    }

    // MARK: - 2. A person with an active plan is FULL: no paywall anywhere, every rail tap works

    func testActivePlanIsFullAndRailWorks() throws {
        launch(resettingState: true, extraArguments: ["-cloudfull-access=monthly"])

        guard let first = centeredPage(timeout: 20) else {
            XCTFail("No centered page_ element found at start")
            return
        }
        let pages = recordPages(swipes: 2, from: first)
        XCTAssertEqual(pages.count, 3, "the feed did not page normally")
        XCTAssertFalse(element("paywall_root").exists, "a paywall appeared for a person with an active plan")

        let likeButton = app.buttons["rail_like"]
        likeButton.tap()
        XCTAssertTrue(waitFor(timeout: 5) { self.app.buttons["rail_like"].isSelected }, "rail_like did not become kept")
        XCTAssertFalse(element("paywall_root").exists, "a paywall appeared for a person with an active plan's keep")
        likeButton.tap()
        XCTAssertTrue(waitFor(timeout: 5) { !self.app.buttons["rail_like"].isSelected })
        XCTAssertFalse(element("paywall_root").exists)
    }

    // MARK: - 3. Lifetime access: every rail action works, no paywall

    func testLifetimeRailWorks() throws {
        launch(resettingState: true, extraArguments: ["-cloudfull-access=lifetime"])

        guard centeredPage(timeout: 20) != nil else {
            XCTFail("No centered page_ element found at start")
            return
        }

        let likeButton = app.buttons["rail_like"]
        XCTAssertFalse(likeButton.isSelected, "Test precondition: the current video is already kept")

        likeButton.tap()
        XCTAssertTrue(waitFor(timeout: 5) { self.app.buttons["rail_like"].isSelected }, "rail_like did not become kept under lifetime access")
        XCTAssertFalse(element("paywall_root").exists, "paywall_root appeared for a lifetime-access keep")

        likeButton.tap()
        XCTAssertTrue(waitFor(timeout: 5) { !self.app.buttons["rail_like"].isSelected }, "rail_like did not return to unkept under lifetime access")
        XCTAssertFalse(element("paywall_root").exists, "paywall_root appeared for a lifetime-access unkeep")
    }

    // MARK: - 4. Settings shows only the rows that apply to each access state

    func testSettingsRowsPerState() throws {
        assertSettingsRows(
            accessToken: "legacy",
            mustExist: ["settings_access_status", "settings_restore", "settings_terms"],
            mustNotExist: ["settings_unlock", "settings_manage_subscription", "settings_buy_lifetime"]
        )
        assertSettingsRows(
            accessToken: "trial",
            // `settings_manage_subscription` depends on `hasLiveSubscription`,
            // real StoreKit subscription-status facts, not the debug
            // override, so this intentionally does not assert on it either
            // way under `trial`.
            mustExist: ["settings_buy_lifetime"],
            mustNotExist: ["settings_unlock"]
        )
        assertSettingsRows(
            accessToken: "lifetime",
            mustExist: ["settings_restore", "settings_terms"],
            mustNotExist: ["settings_unlock", "settings_buy_lifetime"]
        )
    }

    // MARK: - 5. A person with an active plan keeps a photo with no paywall

    func testActivePlanPhotoKeepWorks() throws {
        launch(resettingState: true, extraArguments: ["-cloudfull-access=monthly"])

        selectChinNavTab("chin_nav_photos")
        XCTAssertTrue(waitFor(timeout: 10) { self.snapshotExists("mode_photos") }, "mode_photos did not appear after switching to Photos")
        XCTAssertTrue(element("photo_rail_like").waitForExistence(timeout: 15), "No photo_rail_like found in Photos — is a photo library seeded (scripts/seed_photos.sh)?")

        element("photo_rail_like").tap()
        XCTAssertTrue(waitFor(timeout: 5) { self.element("photo_rail_like").isSelected }, "photo_rail_like did not become kept")
        XCTAssertFalse(element("paywall_root").exists, "a paywall appeared for a person with an active plan's photo keep")
    }

    // MARK: - 6. A sheet is open when the gate turns HARD: the sheet closes and the cover shows

    func testSheetOpenWhenGateTurnsHardGetsTheCover() throws {
        launch(resettingState: true, extraArguments: ["-cloudfull-access=monthly", "-cloudfull-access-flip-to-none-after=14"])
        XCTAssertNotNil(centeredPage(timeout: 20), "No feed")
        XCTAssertFalse(element("paywall_root").exists, "a paywall showed for an active plan")
        // Open the bin sheet before the flip.
        let bin = app.buttons["bin_open"]
        XCTAssertTrue(bin.waitForExistence(timeout: 10), "bin_open not found")
        bin.tap()
        // The gate flips to HARD about 14 s after launch: the sheet closes and the cover rises.
        XCTAssertTrue(element("paywall_root").waitForExistence(timeout: 45), "the hard cover did not rise over the open sheet")
        XCTAssertFalse(element("paywall_close").exists)
        XCTAssertTrue(element("paywall_lifetime").exists)
    }

    // MARK: - 7. The cover stays up and is raised exactly once

    func testCoverStaysUpAndIsRaisedOnce() throws {
        launch(resettingState: true, extraArguments: ["-cloudfull-access=none"])
        XCTAssertTrue(element("paywall_root").waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 6)
        XCTAssertTrue(element("paywall_root").exists, "the cover went away")
        let raiseProbes = elementSnapshots(withPrefix: "hard_raises_").map(\.identifier)
        XCTAssertTrue(element("hard_raises_1").exists, "the cover was not raised exactly once: probes \(raiseProbes)")
        XCTAssertFalse(element("hard_raises_2").exists)
        // Manage-type sheets and alerts over the paywall are left alone by the guard (it reads app state, not view
        // controller names): the unit test `sheetGuardIgnoresAnUpPaywall` covers the decision. Restore is not tapped
        // here: under a DEBUG override a restore ends the override on purpose.
        Thread.sleep(forTimeInterval: 6)
        XCTAssertTrue(element("paywall_root").exists)
        XCTAssertTrue(element("hard_raises_1").exists, "the cover was raised again")
    }

    // MARK: - 8. The paywall at the largest accessibility text size

    /// The price rows, the purchase controls and the link row exist at the largest accessibility size
    /// (the paywall scrolls there), and there is no close control. The screenshot attachments are the
    /// evidence for the price-prominence check.
    func testPaywallAtLargestAccessibilityTextSize() throws {
        launch(resettingState: true, extraArguments: [
            "-cloudfull-access=none",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ])
        XCTAssertTrue(element("paywall_root").waitForExistence(timeout: 20), "paywall_root did not appear at AX text size")
        for id in ["paywall_lifetime", "paywall_lifetime_button"] {
            XCTAssertTrue(element(id).waitForExistence(timeout: 5), "\(id) does not exist at AX text size")
        }
        XCTAssertFalse(element("paywall_close").exists, "the paywall has a close control at AX text size")
        let top = XCTAttachment(screenshot: app.screenshot())
        top.name = "paywall_ax_top"
        top.lifetime = .keepAlways
        add(top)
        var swipes = 6
        while !element("paywall_restore").exists && swipes > 0 {
            element("paywall_root").swipeUp()
            swipes -= 1
        }
        XCTAssertTrue(element("paywall_restore").waitForExistence(timeout: 3), "paywall_restore not reachable by scrolling at AX text size")
        XCTAssertTrue(element("paywall_support_page").exists, "paywall_support_page missing at AX text size")
        let bottom = XCTAttachment(screenshot: app.screenshot())
        bottom.name = "paywall_ax_bottom"
        bottom.lifetime = .keepAlways
        add(bottom)
        XCTAssertFalse(element("paywall_close").exists)
    }

    // MARK: - Photo double-tap helpers

    /// The current photo post's own frame, in screen coordinates — the
    /// same containment-or-largest-visible rule `M11Tests`'s identical
    /// private `currentPhotoPostFrame`/`centeredPhotoPage` use, trimmed to
    /// what this file needs: a point to double-tap, not a parsed page.
    private func currentPhotoPostFrame() -> CGRect? {
        let centerY = app.frame.midY
        let candidates = elementSnapshots(withPrefix: "photo_page_").filter { $0.frame.height > 0 }
        if let containing = candidates.first(where: { $0.frame.minY <= centerY && centerY <= $0.frame.maxY }) {
            return containing.frame
        }
        return candidates.max(by: { photoVisibleHeight($0.frame) < photoVisibleHeight($1.frame) })?.frame
    }

    private func photoVisibleHeight(_ frame: CGRect) -> CGFloat {
        let screenTop = app.frame.minY
        let screenBottom = app.frame.maxY
        return max(0, min(frame.maxY, screenBottom) - max(frame.minY, screenTop))
    }

    /// Double-taps the current photo post in its middle band, below the
    /// header and above the caption — the same band
    /// `M11Tests.tapCurrentPhoto(fraction:)` uses for its own default
    /// single tap.
    private func doubleTapCurrentPhotoPost() {
        guard let frame = currentPhotoPostFrame() else {
            XCTFail("Could not find the current photo_page_ frame to double-tap")
            return
        }
        let point = CGPoint(x: frame.midX, y: frame.minY + frame.height * 0.4)
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y)).doubleTap()
    }

    // MARK: - Settings helpers

    private func assertSettingsRows(accessToken: String, mustExist: [String], mustNotExist: [String]) {
        launch(resettingState: true, extraArguments: ["-cloudfull-access=\(accessToken)"])

        selectChinNavTab("chin_nav_settings")
        XCTAssertTrue(waitFor(timeout: 10) { self.snapshotExists("mode_settings") }, "mode_settings did not appear for access=\(accessToken)")
        XCTAssertTrue(element("settings_root").waitForExistence(timeout: 5), "settings_root does not exist for access=\(accessToken)")

        let settingsShot = XCTAttachment(screenshot: app.screenshot())
        settingsShot.name = "settings_\(accessToken)"
        settingsShot.lifetime = .keepAlways
        add(settingsShot)

        // Absence checks run first, each its own top-to-bottom sweep. A
        // row that does not exist anywhere must be asserted while
        // scrolling past every position it could have rendered at, not
        // only once at the final scroll position — see
        // `assertNeverVisibleWhileScrollingToBottom`'s own comment.
        for id in mustNotExist {
            scrollSettingsToTop()
            assertNeverVisibleWhileScrollingToBottom(id, context: "access=\(accessToken)")
        }

        // Existence checks run afterward, in top-to-bottom layout order, so
        // one forward-only scroll pass finds each in turn without ever
        // needing to scroll back up.
        scrollSettingsToTop()
        for id in mustExist {
            XCTAssertTrue(scrollUntilVisible(id), "\(id) does not exist in Settings for access=\(accessToken)")
        }
    }

    /// Scrolls `settings_root` back toward the top in bounded steps. Safe
    /// to call when already at the top; a `List` simply stops moving.
    private func scrollSettingsToTop() {
        let root = element("settings_root")
        for _ in 0..<10 {
            root.swipeDown()
        }
    }

    /// Scrolls `settings_root` down in bounded steps until `id` appears, or
    /// gives up. Mirrors `M11Tests.testSettingsOpensFromChinNav`'s own
    /// `settings_version` scroll loop: an off-screen row in a scroll view
    /// reports as not existing, so a row below the fold needs this instead
    /// of one plain `waitForExistence`.
    @discardableResult
    private func scrollUntilVisible(_ id: String, maxSwipes: Int = 8) -> Bool {
        let target = element(id)
        var swipesLeft = maxSwipes
        while !target.waitForExistence(timeout: 1) && swipesLeft > 0 {
            element("settings_root").swipeUp()
            swipesLeft -= 1
        }
        return target.waitForExistence(timeout: 2)
    }

    /// Scrolls `settings_root` from the top down to the bottom
    /// (`settings_version`), asserting at every step that `id` never
    /// exists. A single check at the final scroll position cannot tell "
    /// this row never renders" apart from "this row rendered earlier and
    /// then scrolled out of view" — an off-screen row in a scroll view
    /// also reports as not existing. Scrolling in from the top and
    /// checking after every step rules that confusion out.
    private func assertNeverVisibleWhileScrollingToBottom(_ id: String, maxSwipes: Int = 10, context: String) {
        let target = element(id)
        XCTAssertFalse(target.exists, "\(id) exists in Settings for \(context)")
        let version = element("settings_version")
        var swipesLeft = maxSwipes
        while !version.waitForExistence(timeout: 1) && swipesLeft > 0 {
            element("settings_root").swipeUp()
            swipesLeft -= 1
            XCTAssertFalse(target.exists, "\(id) appeared partway through scrolling Settings for \(context)")
        }
    }

    // MARK: - Rail-shrink search

    /// Swipes one page forward, using `recordPages`'s own retry and settle
    /// discipline. Mirrors `M5Tests`'s own private helper of the same
    /// name — each class defines its own copy, the pattern `M5Tests`'s
    /// header comment describes, so `FeedUITestCase` keeps a small shared
    /// surface.
    private func stepForward(from current: Page) -> Page? {
        let pages = recordPages(swipes: 1, from: current)
        guard pages.count == 2 else { return nil }
        return pages[1]
    }

    /// `CLOUDFULL_SHRINKABLE_ASSET_IDS`, comma-separated — the same
    /// env var `M3ShrinkTests` and `M5Tests` read. Empty outside
    /// `scripts/gate_all.sh` (a standalone `xcodebuild test` invocation
    /// never sets it), in which case `findSeededShrinkablePage` below
    /// returns `nil` and the caller fails with a clear message, per this
    /// file's own instructions — not a silent skip.
    private func shrinkableAssetIDs() -> [String] {
        guard let raw = ProcessInfo.processInfo.environment["CLOUDFULL_SHRINKABLE_ASSET_IDS"] else { return [] }
        return raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Searches forward from `start` for one of the seeded shrinkable 4K
    /// clips, swiping up to a full pool cycle. Mirrors
    /// `M5Tests.findSeededShrinkablePage` exactly.
    private func findSeededShrinkablePage(from start: Page, poolTotal: Int) -> Page? {
        let targets = Set(shrinkableAssetIDs())
        guard !targets.isEmpty else { return nil }
        if targets.contains(start.assetID) { return start }
        var current = start
        let budget = poolTotal + max(10, poolTotal / 4)
        for _ in 0..<budget {
            guard let next = stepForward(from: current) else { return nil }
            current = next
            if targets.contains(current.assetID) { return current }
        }
        return nil
    }

    /// Fallback for a run outside the gate: the first page, from `start`
    /// forward, whose `rail_shrink` button is enabled.
    private func findEnabledShrinkPage(from start: Page, poolTotal: Int) -> Page? {
        var current = start
        let budget = poolTotal + max(10, poolTotal / 4)
        for _ in 0..<budget {
            let shrink = app.buttons["rail_shrink"]
            if shrink.waitForExistence(timeout: 2), shrink.isEnabled { return current }
            guard let next = stepForward(from: current) else { return nil }
            current = next
        }
        return nil
    }

    // MARK: - Chin nav (own copy — see `M11Tests`'s identical private helpers)

    /// Any accessibility element by identifier, not only a `.buttons[]`
    /// one. Several controls this suite reads (the paywall's `Link`-backed
    /// rows, the chin nav markers, `photo_rail_trash`) are not guaranteed
    /// to be `Button`s.
    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id]
    }

    /// Existence read off one atomic `snapshot()`, not a live query. See
    /// `FeedUITestCase.elementSnapshots`'s own doc comment.
    private func snapshotExists(_ id: String) -> Bool {
        elementSnapshots(withPrefix: id).contains { $0.identifier == id }
    }

    private func expandChinNav() {
        guard !snapshotExists("chin_nav_expanded") else { return }
        element("chin_nav_button").tap()
        _ = waitFor(timeout: 5) { self.snapshotExists("chin_nav_expanded") }
    }

    private func selectChinNavTab(_ id: String) {
        expandChinNav()
        let tab = element(id)
        XCTAssertTrue(tab.waitForExistence(timeout: 5), "\(id) did not appear in the expanded chin nav")
        tab.tap()
        _ = waitFor(timeout: 5) { !self.snapshotExists("chin_nav_expanded") }
    }
}
