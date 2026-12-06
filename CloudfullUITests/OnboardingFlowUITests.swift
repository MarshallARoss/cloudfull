//
//  OnboardingFlowUITests.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import XCTest

/// The real six-screen first-run onboarding, driven through the app and the
/// real iOS Photos alert. The other UI tests take the
/// `-cloudfull-reset-deck-state` shortcut (screen 4 only); these do not,
/// except the replay test, which starts from the feed.
///
/// Run `xcrun simctl privacy <udid> reset photos com.cloudfull.app` before
/// `testA` and pass `TEST_RUNNER_ONBOARDING_SHOTS_DIR=<folder>` to also write
/// every screenshot as a PNG file. Test A leaves full photo access granted,
/// which the other tests need.
final class OnboardingFlowUITests: FeedUITestCase {

    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    // MARK: Helpers

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id] }

    private func snapshotExists(_ id: String) -> Bool {
        elementSnapshots(withPrefix: id).contains { $0.identifier == id }
    }

    /// Attaches a screenshot to the result bundle and, when
    /// `ONBOARDING_SHOTS_DIR` is set, also writes it as `<name>.png`.
    private func shot(_ name: String, screen: Bool = false) {
        let screenshot = screen ? XCUIScreen.main.screenshot() : app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let dir = ProcessInfo.processInfo.environment["ONBOARDING_SHOTS_DIR"], !dir.isEmpty else { return }
        do {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        } catch {
            print("OnboardingFlowUITests: could not write \(name).png to \(dir): \(error)")
        }
    }

    private func note(_ name: String, _ text: String) {
        let attachment = XCTAttachment(string: text)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        print("OnboardingFlowUITests \(name): \(text)")
    }

    /// Waits for a screen title, and (after the slide) for every other
    /// onboarding title to be gone. The slide shows two screens briefly.
    private func waitForScreen(_ titleID: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element(titleID).waitForExistence(timeout: timeout), "\(titleID) did not appear", file: file, line: line)
        let others = ["onboarding_title_welcome", "onboarding_title_whatItDoes", "onboarding_title",
                      "onboarding_title_allowAccess", "onboarding_title_notifications", "onboarding_title_subscribe"]
            .filter { $0 != titleID }
        XCTAssertTrue(waitFor(timeout: 5) { others.allSatisfy { !self.snapshotExists($0) } },
                      "the old screen did not leave after the slide to \(titleID)", file: file, line: line)
        // The silhouettes drift 1.3 s: let the picture rest.
        Thread.sleep(forTimeInterval: 1.5)
    }

    private func tapContinue(file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons["Continue"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Continue not found", file: file, line: line)
        button.tap()
    }

    private func titles() -> [String] {
        elementSnapshots(withPrefix: "onboarding_title").map(\.identifier)
    }

    // MARK: A: the whole first run on fresh permissions

    func testA_FullSixScreenFlowOnFreshPermissions() throws {
        // Fresh Photos state. `-cloudfull-reset-deck-state` is NOT passed: it takes the test shortcut.
        app.resetAuthorizationStatus(for: .photos)
        app.launchArguments = ["-cloudfull-access=none"]
        app.launch()

        waitForScreen("onboarding_title_welcome", timeout: 15)
        XCTAssertFalse(app.staticTexts["No account. Your photos and videos stay in your library."].exists)
        shot("1-welcome")
        tapContinue()

        waitForScreen("onboarding_title_whatItDoes")
        shot("2-what-it-does")
        tapContinue()

        waitForScreen("onboarding_title")
        shot("3-how-it-works")
        tapContinue()

        waitForScreen("onboarding_title_allowAccess")
        shot("4-allow-full-access")
        tapContinue()

        // The real iOS Photos alert.
        let alert = springboard.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 15), "The iOS Photos alert did not appear")
        Thread.sleep(forTimeInterval: 0.8)
        shot("4b-ios-photos-alert", screen: true)
        // One atomic snapshot: live queries can fail when the alert tree changes mid-read.
        var texts: [String] = []
        var buttons: [String] = []
        if let root = try? alert.snapshot() {
            var stack: [XCUIElementSnapshot] = [root]
            var ordered: [XCUIElementSnapshot] = []
            while let node = stack.popLast() {
                ordered.append(node)
                stack.append(contentsOf: node.children.reversed())
            }
            for node in ordered {
                if node.elementType == .staticText, !node.label.isEmpty { texts.append(node.label) }
                if node.elementType == .button, !node.label.isEmpty { buttons.append(node.label) }
            }
        }
        note("photos-alert-buttons", "texts: \(texts.joined(separator: " | "))\nbuttons in order: \(buttons.joined(separator: " | "))")
        let allow = springboard.buttons["Allow Full Access"]
        XCTAssertTrue(allow.waitForExistence(timeout: 5), "No Allow Full Access button on the alert")
        allow.tap()
        // A second confirmation can follow (same as M5Tests.grantFullAccessConfirmationIfShown).
        let confirm = springboard.buttons["Allow Full Access"]
        if confirm.waitForExistence(timeout: 3) { confirm.tap() }

        // Screen 5. If screen 6 shows instead, iOS already has a notification answer.
        let five = element("onboarding_title_notifications")
        if !five.waitForExistence(timeout: 15) {
            if element("onboarding_title_subscribe").exists {
                XCTFail("iOS already has a notification answer on this simulator; screen 5 was auto-skipped. Needs a fresh app install, ask the owner before uninstalling.")
            } else {
                XCTFail("Screen 5 did not appear after the Photos answer. Titles: \(titles())")
            }
            return
        }
        waitForScreen("onboarding_title_notifications")
        shot("5-daily-clean-up")
        let skip = app.buttons["onboarding_skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5))
        skip.tap()

        waitForScreen("onboarding_title_subscribe")
        shot("6-subscribe-or-try")
        let tryFirst = app.buttons["onboarding_try_it_first"]
        XCTAssertTrue(tryFirst.waitForExistence(timeout: 5))
        tryFirst.tap()

        // The feed, already loaded (spec 3.6). The feed is accessibility-hidden
        // while the screens are up, so the check starts at the tap: the
        // loading pill (`videos_loading`, shown only while the first deck is
        // not dealt) must not show at any poll in the first 2 seconds, and a
        // page must be centred within 3 seconds. A feed that still loads
        // after the reveal fails the first check.
        var loadingSeen = false
        let pollUntil = Date().addingTimeInterval(2)
        repeat {
            if snapshotExists("videos_loading") { loadingSeen = true }
            Thread.sleep(forTimeInterval: 0.1)
        } while Date() < pollUntil
        XCTAssertFalse(loadingSeen, "The loading pill showed after Try it first: the feed was not ready at the reveal")
        XCTAssertNotNil(centeredPage(timeout: 3), "No page_ element within 3 s after Try it first")
        XCTAssertTrue(waitFor(timeout: 10) { self.snapshotExists("feed_hold_0") }, "feed_hold_0 did not appear: the hold did not lift")
        XCTAssertTrue(titles().isEmpty, "An onboarding title is still on screen: \(titles())")
        shot("7-feed")
    }

    // MARK: B: Subscribe now hands over to the loaded feed

    func testB_SubscribeNowHandsOverToLoadedFeed() throws {
        app.launchArguments = ["-cloudfull-onboarding-stage=subscribe", "-cloudfull-access=none"]
        app.launch()
        if element("onboarding_title_welcome").waitForExistence(timeout: 3) {
            throw XCTSkip("Photos not authorized; run testA first")
        }
        waitForScreen("onboarding_title_subscribe", timeout: 15)
        XCTAssertTrue(waitFor(timeout: 10) { self.snapshotExists("feed_hold_1") }, "feed_hold_1 not seen while screen 6 shows")
        let subscribe = app.buttons["onboarding_subscribe_now"]
        XCTAssertTrue(subscribe.waitForExistence(timeout: 5))
        subscribe.tap()
        XCTAssertTrue(element("paywall_root").waitForExistence(timeout: 10), "The paywall did not open from screen 6")
        Thread.sleep(forTimeInterval: 1.0)
        shot("6b-paywall-from-onboarding")
        let close = element("paywall_close")
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        close.tap()
        // The feed must already be loaded: the loading pill must not show in the
        // first 2 seconds after the tap.
        var loadingSeen = false
        let pollUntil = Date().addingTimeInterval(2)
        repeat {
            if snapshotExists("videos_loading") { loadingSeen = true }
            Thread.sleep(forTimeInterval: 0.1)
        } while Date() < pollUntil
        XCTAssertFalse(loadingSeen, "The loading pill showed after the paywall closed: the feed was not ready")
        XCTAssertTrue(waitFor(timeout: 10) { !self.snapshotExists("paywall_root") }, "The paywall stayed open")
        XCTAssertTrue(waitFor(timeout: 10) { self.snapshotExists("feed_hold_0") }, "feed_hold_0 did not appear after the paywall closed")
        XCTAssertNotNil(centeredPage(timeout: 30), "No page_ element after the paywall closed")
        XCTAssertTrue(titles().isEmpty, "An onboarding title is still on screen: \(titles())")
    }

    // MARK: C: the Settings replay shows all six screens

    func testC_SettingsReplayShowsAllSixScreens() throws {
        launch(resettingState: true)
        XCTAssertNotNil(centeredPage(timeout: 30), "No feed before opening Settings")
        // Chin nav to Settings, as M11Tests.testSettingsOpensFromChinNav does.
        if !snapshotExists("chin_nav_expanded") {
            element("chin_nav_button").tap()
            _ = waitFor(timeout: 5) { self.snapshotExists("chin_nav_expanded") }
        }
        let tab = element("chin_nav_settings")
        XCTAssertTrue(tab.waitForExistence(timeout: 5))
        tab.tap()
        XCTAssertTrue(waitFor(timeout: 10) { self.snapshotExists("mode_settings") })
        XCTAssertTrue(element("settings_root").waitForExistence(timeout: 5))
        var swipes = 8
        while !element("settings_reset_onboarding").waitForExistence(timeout: 1) && swipes > 0 {
            element("settings_root").swipeUp()
            swipes -= 1
        }
        let replay = element("settings_reset_onboarding")
        XCTAssertTrue(replay.waitForExistence(timeout: 5), "settings_reset_onboarding not found")
        XCTAssertFalse(app.buttons["Show welcome screen"].exists, "The old Show welcome screen button is still there")
        replay.tap()

        waitForScreen("onboarding_title_welcome")
        tapContinue()
        waitForScreen("onboarding_title_whatItDoes")
        tapContinue()
        waitForScreen("onboarding_title")
        tapContinue()
        waitForScreen("onboarding_title_allowAccess")
        tapContinue()   // Photos is full: just goes on, no iOS alert
        waitForScreen("onboarding_title_notifications")
        app.buttons["onboarding_skip"].tap()
        waitForScreen("onboarding_title_subscribe")
        app.buttons["onboarding_try_it_first"].tap()

        XCTAssertTrue(element("settings_root").waitForExistence(timeout: 10), "Settings did not come back after the replay")
        XCTAssertTrue(waitFor(timeout: 10) { self.snapshotExists("mode_settings") })
        XCTAssertTrue(titles().isEmpty)
        Thread.sleep(forTimeInterval: 0.5)
        shot("8-replay-back-in-settings")
    }

    // MARK: D: the shortcut every other UI test uses still works on fresh permissions

    func testD_ResetShortcutShowsScreenFourOnlyAndGrantsThroughContinue() throws {
        app.resetAuthorizationStatus(for: .photos)
        app.launchArguments = ["-cloudfull-reset-deck-state"]
        app.launch()
        // Screen 4 is the first frame; screens 1-3 and 5-6 never show on this path.
        XCTAssertTrue(element("onboarding_title_allowAccess").waitForExistence(timeout: 15), "screen 4 is not the first screen under the test shortcut")
        XCTAssertFalse(element("onboarding_title_welcome").exists)
        grantPhotoAccessIfAsked()
        let page = centeredPage(timeout: 30)
        if page == nil {
            shot("D-failure")
            note("D-state", "app.state=\(app.state.rawValue)\n\(app.debugDescription.prefix(3000))")
        }
        XCTAssertNotNil(page, "No feed after Continue and Allow Full Access under the shortcut")
        XCTAssertFalse(element("onboarding_title_notifications").exists, "screen 5 showed under the shortcut")
        XCTAssertFalse(element("onboarding_title_subscribe").exists, "screen 6 showed under the shortcut")
    }
}
