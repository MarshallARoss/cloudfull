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
                      "onboarding_title_allowAccess", "onboarding_title_walkthrough",
                      "onboarding_title_notifications", "onboarding_title_subscribe"]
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

    /// Screen 5 shows no button until the time wheel moved: moves it, as a person does.
    private func moveReminderWheel(file: StaticString = #filePath, line: UInt = #line) {
        let wheel = app.pickerWheels.firstMatch
        XCTAssertTrue(wheel.waitForExistence(timeout: 5), "no time wheel", file: file, line: line)
        XCTAssertFalse(app.buttons["onboarding_skip"].exists, "a button shows before the wheel moved", file: file, line: line)
        // A drag from the middle of the wheel, as a finger does: `swipeUp()` on the wheel element does not reach it.
        let before = wheel.value as? String
        let middle = wheel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -90)),
                     withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(waitFor(timeout: 10) { (wheel.value as? String) != before }, "the time wheel did not move",
                      file: file, line: line)
    }

    /// True while the app's real share sheet (the walk-through's last beat)
    /// is up.
    private var shareSheetIsUp: Bool {
        app.otherElements["ActivityListView"].exists || app.collectionViews["ActivityListView"].exists
            || app.otherElements["share_sheet"].exists
    }

    /// The demo ends by itself (about 24 s in): `Continue` shows, with the
    /// "Share with a friend" link above it. Nothing opens the share sheet
    /// by itself. Waits up to 70 s for `Continue`.
    private func waitForWalkthroughEnd(file: StaticString = #filePath, line: UInt = #line) {
        let next = app.buttons["onboarding_walkthrough_continue"]
        XCTAssertTrue(waitFor(timeout: 70) { next.exists },
                      "Continue did not show at the end of the demo", file: file, line: line)
        XCTAssertFalse(shareSheetIsUp, "the share sheet opened by itself", file: file, line: line)
        XCTAssertTrue(app.buttons["onboarding_walkthrough_share_link"].waitForExistence(timeout: 5),
                      "the Share with a friend link did not show with Continue", file: file, line: line)
        XCTAssertFalse(app.buttons["onboarding_walkthrough_skip"].exists, "Skip is still there at the end", file: file, line: line)
    }

    /// The walk-through, when it shows: waits for its end (about 24 s in),
    /// then taps its own Continue. Returns false when the walk-through did not
    /// show (fewer than 3 videos in the library).
    @discardableResult
    private func playWalkthroughIfShown(shotName: String? = nil, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let walk = element("onboarding_title_walkthrough")
        let five = element("onboarding_title_notifications")
        _ = waitFor(timeout: 15) { walk.exists || five.exists }
        guard walk.exists else {
            note("walkthrough", "not shown: fewer than 3 videos, or skipped")
            return false
        }
        waitForScreen("onboarding_title_walkthrough", file: file, line: line)
        if let shotName { shot(shotName) }
        waitForWalkthroughEnd(file: file, line: line)
        let next = app.buttons["onboarding_walkthrough_continue"]
        XCTAssertTrue(next.waitForExistence(timeout: 10), "the walk-through Continue did not appear", file: file, line: line)
        next.tap()
        return true
    }

    /// Continue on "Keep the best": the paywall shows for a locked person.
    private func tapSubscribeContinue(file: StaticString = #filePath, line: UInt = #line) {
        let next = app.buttons["onboarding_subscribe_continue"]
        XCTAssertTrue(next.waitForExistence(timeout: 5), "onboarding_subscribe_continue not found", file: file, line: line)
        next.tap()
    }

    private func titles() -> [String] {
        elementSnapshots(withPrefix: "onboarding_title").map(\.identifier)
    }

    // MARK: A: the whole first run on fresh permissions

    func testA_FullFlowOnFreshPermissions() throws {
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

        // The walk-through (3 or more videos), then screen 5.
        // The simulator library holds 3 or more videos: the walk-through must show.
        XCTAssertTrue(playWalkthroughIfShown(shotName: "4c-walkthrough"), "the walk-through did not show")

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
        moveReminderWheel()
        let skip = app.buttons["onboarding_skip"]
        let enable = app.buttons["onboarding_enable_notifications"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5) && enable.exists)
        XCTAssertLessThan(skip.frame.minY, enable.frame.minY, "Skip must sit above Enable notifications")
        skip.tap()

        waitForScreen("onboarding_title_subscribe")
        shot("6-subscribe-or-try")
        // ONE button on the last screen.
        let onboardingButtons = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'onboarding_'"))
        XCTAssertEqual(onboardingButtons.count, 1, "Keep the best must have one button: \(onboardingButtons.allElementsBoundByIndex.map(\.identifier))")
        XCTAssertTrue(app.buttons["onboarding_subscribe_continue"].exists)
        tapSubscribeContinue()
        // A person with no plan sees the paywall at the end of the first run, and it has no close button.
        XCTAssertTrue(element("paywall_root").waitForExistence(timeout: 30), "The paywall did not open after Continue")
        Thread.sleep(forTimeInterval: 1.0)
        shot("6a-paywall-after-continue")
        XCTAssertFalse(element("paywall_close").exists, "the paywall has a close button")
        XCTAssertTrue(element("paywall_monthly").exists && element("paywall_lifetime").exists)
    }

    // MARK: B: Continue on "Keep the best" hands over to the loaded feed

    func testB_SubscribeContinueRaisesThePaywallWithNoClose() throws {
        app.launchArguments = ["-cloudfull-onboarding-stage=subscribe", "-cloudfull-access=none"]
        app.launch()
        if element("onboarding_title_welcome").waitForExistence(timeout: 3) {
            throw XCTSkip("Photos not authorized; run testA first")
        }
        waitForScreen("onboarding_title_subscribe", timeout: 15)
        XCTAssertTrue(waitFor(timeout: 10) { self.snapshotExists("feed_hold_1") }, "feed_hold_1 not seen while screen 6 shows")
        XCTAssertFalse(app.buttons["onboarding_subscribe_now"].exists, "the old Subscribe now button is still there")
        XCTAssertFalse(app.buttons["onboarding_try_it_first"].exists, "the old Try it first button is still there")
        tapSubscribeContinue()
        XCTAssertTrue(element("paywall_root").waitForExistence(timeout: 30), "The paywall did not open from screen 6")
        Thread.sleep(forTimeInterval: 1.0)
        shot("6b-paywall-from-onboarding")
        XCTAssertFalse(element("paywall_close").exists, "the paywall has a close button")
    }

    // MARK: C: the Settings replay shows all the screens

    /// From a launched feed to the first replay screen: opens Settings and
    /// taps "Show onboarding again".
    private func startSettingsReplay() {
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
    }

    func testC_SettingsReplayShowsAllScreens() throws {
        startSettingsReplay()

        waitForScreen("onboarding_title_welcome")
        tapContinue()
        waitForScreen("onboarding_title_whatItDoes")
        tapContinue()
        waitForScreen("onboarding_title")
        tapContinue()
        waitForScreen("onboarding_title_allowAccess")
        tapContinue()   // Photos is full: just goes on, no iOS alert
        XCTAssertTrue(playWalkthroughIfShown(), "the replay did not play the walk-through")
        waitForScreen("onboarding_title_notifications")
        // Skip sits above Enable notifications.
        moveReminderWheel()
        let skip = app.buttons["onboarding_skip"]
        let enable = app.buttons["onboarding_enable_notifications"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5) && enable.exists)
        XCTAssertLessThan(skip.frame.minY, enable.frame.minY, "Skip must sit above Enable notifications")
        skip.tap()
        waitForScreen("onboarding_title_subscribe")
        tapSubscribeContinue()
        // Unlocked: the replay ends. Locked: the Settings paywall shows first.
        if element("paywall_root").waitForExistence(timeout: 3) {
            let close = element("paywall_close")
            XCTAssertTrue(close.waitForExistence(timeout: 5))
            close.tap()
        }

        XCTAssertTrue(element("settings_root").waitForExistence(timeout: 10), "Settings did not come back after the replay")
        XCTAssertTrue(waitFor(timeout: 10) { self.snapshotExists("mode_settings") })
        XCTAssertTrue(titles().isEmpty)
        Thread.sleep(forTimeInterval: 0.5)
        shot("8-replay-back-in-settings")
    }

    // MARK: C2: Skip on the walk-through

    func testC2_SkipOnTheWalkthroughLandsOnNotifications() throws {
        startSettingsReplay()
        waitForScreen("onboarding_title_welcome")
        tapContinue()
        waitForScreen("onboarding_title_whatItDoes")
        tapContinue()
        waitForScreen("onboarding_title")
        tapContinue()
        waitForScreen("onboarding_title_allowAccess")
        tapContinue()   // Photos is full: just goes on, no iOS alert
        waitForScreen("onboarding_title_walkthrough")
        let skip = app.buttons["onboarding_walkthrough_skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5), "Skip is not on the walk-through")
        XCTAssertFalse(app.buttons["onboarding_walkthrough_continue"].exists, "Continue shows before the end")
        // Mid-demo.
        Thread.sleep(forTimeInterval: 4)
        skip.tap()
        waitForScreen("onboarding_title_notifications")
        XCTAssertFalse(shareSheetIsUp, "Skip must not open the share sheet")
        shot("c2-after-skip")
        moveReminderWheel()
        let skip5 = app.buttons["onboarding_skip"]
        XCTAssertTrue(skip5.waitForExistence(timeout: 5), "no button after the wheel moved")
        skip5.tap()
        waitForScreen("onboarding_title_subscribe")
        tapSubscribeContinue()
        if element("paywall_root").waitForExistence(timeout: 3) {
            let close = element("paywall_close")
            XCTAssertTrue(close.waitForExistence(timeout: 5))
            close.tap()
        }
        XCTAssertTrue(element("settings_root").waitForExistence(timeout: 10), "Settings did not come back after the replay")
    }

    // MARK: D: the shortcut every other UI test uses still works on fresh permissions

    func testD_ResetShortcutShowsScreenFourOnlyAndGrantsThroughContinue() throws {
        app.resetAuthorizationStatus(for: .photos)
        app.launchArguments = ["-cloudfull-reset-deck-state"]
        app.launch()
        // Screen 4 is the first frame; screens 1-3, the walk-through and 5-6 never show on this path.
        XCTAssertTrue(element("onboarding_title_allowAccess").waitForExistence(timeout: 15), "screen 4 is not the first screen under the test shortcut")
        XCTAssertFalse(element("onboarding_title_welcome").exists)
        grantPhotoAccessIfAsked()
        let page = centeredPage(timeout: 30)
        if page == nil {
            shot("D-failure")
            note("D-state", "app.state=\(app.state.rawValue)\n\(app.debugDescription.prefix(3000))")
        }
        XCTAssertNotNil(page, "No feed after Continue and Allow Full Access under the shortcut")
        XCTAssertFalse(element("onboarding_title_walkthrough").exists, "the walk-through showed under the shortcut")
        XCTAssertFalse(element("onboarding_title_notifications").exists, "screen 5 showed under the shortcut")
        XCTAssertFalse(element("onboarding_title_subscribe").exists, "screen 6 showed under the shortcut")
    }

    // MARK: H: the hard paywall (1.3.3). `-cloudfull-access=none` is a never-paid person.

    func testH1_OnboardingEndPaywallIsHardWithNoClose() throws {
        app.launchArguments = ["-cloudfull-onboarding-stage=subscribe", "-cloudfull-access=none"]
        app.launch()
        if element("onboarding_title_welcome").waitForExistence(timeout: 3) {
            throw XCTSkip("Photos not authorized; run testA first")
        }
        waitForScreen("onboarding_title_subscribe", timeout: 15)
        let onboardingFrame = app.buttons["onboarding_subscribe_continue"].frame
        tapSubscribeContinue()
        XCTAssertTrue(element("paywall_root").waitForExistence(timeout: 10), "The paywall did not open from screen 6")
        Thread.sleep(forTimeInterval: 1.0)
        shot("H1-hard-paywall-onboarding")
        // The trial button sits exactly where the onboarding primary button was.
        let trialFrame = element("paywall_monthly_button").frame
        XCTAssertEqual(trialFrame.minX, onboardingFrame.minX, accuracy: 1.0, "trial button x \(trialFrame) vs onboarding \(onboardingFrame)")
        XCTAssertEqual(trialFrame.maxY, onboardingFrame.maxY, accuracy: 1.0, "trial button bottom \(trialFrame) vs onboarding \(onboardingFrame)")
        XCTAssertEqual(trialFrame.width, onboardingFrame.width, accuracy: 1.0)
        XCTAssertEqual(trialFrame.height, onboardingFrame.height, accuracy: 1.0)
        XCTAssertEqual(element("paywall_title").label, "Try & Buy Cloudfull")
        XCTAssertTrue(element("paywall_monthly").exists && element("paywall_lifetime").exists && element("paywall_restore").exists)
        XCTAssertFalse(element("paywall_close").exists, "the hard paywall has a close button")
        // Still up after a wait: nothing closes it.
        Thread.sleep(forTimeInterval: 2.0)
        XCTAssertTrue(element("paywall_root").exists)
    }

    func testH2_ExistingFreeUserGetsTheHardPaywallOverTheFeed() throws {
        launch(resettingState: true, extraArguments: ["-cloudfull-access=none"])
        XCTAssertTrue(element("paywall_root").waitForExistence(timeout: 20), "The hard paywall did not rise on its own")
        Thread.sleep(forTimeInterval: 1.0)
        shot("H2-hard-paywall-feed")
        XCTAssertEqual(element("paywall_title").label, "Try & Buy Cloudfull")
        XCTAssertFalse(element("paywall_close").exists, "the hard paywall has a close button")
        // No trial in the test store: "Subscribe" on the primary button, the lifetime line with "Buy now".
        XCTAssertTrue(app.buttons["Subscribe"].exists || element("paywall_monthly_button").exists)
        XCTAssertTrue(element("paywall_terms_text").exists)
        XCTAssertTrue(element("paywall_lifetime").exists)
        XCTAssertFalse(element("paywall_trial_primary").exists, "trial wording shows with no introductory offer")
    }

    func testH3_ActiveMonthlyIsFullWithNoPaywall() throws {
        launch(resettingState: true, extraArguments: ["-cloudfull-access=monthly"])
        XCTAssertNotNil(centeredPage(timeout: 20), "A person with an active plan must reach the feed")
        XCTAssertFalse(element("paywall_root").exists, "a person with an active plan got a paywall with no rail tap")
        app.buttons["rail_like"].tap()
        XCTAssertFalse(element("paywall_root").waitForExistence(timeout: 3), "a paywall appeared on a rail tap: none exists for a person with a plan")
        XCTAssertTrue(waitFor(timeout: 5) { self.app.buttons["rail_like"].isSelected }, "the keep did not run")
    }

    func testH4_LapsedPlanIsHardLikeNeverPaid() throws {
        launch(resettingState: true, extraArguments: ["-cloudfull-access=lapsed"])
        XCTAssertTrue(element("paywall_root").waitForExistence(timeout: 20), "a plan that ended did not get the paywall")
        XCTAssertFalse(element("paywall_close").exists, "the paywall has a close button")
    }

    // MARK: Settings: the cancel-monthly alert opens Manage Subscriptions

    func testS1_SettingsCancelAlertOpensManageSubscriptions() throws {
        launch(resettingState: true, extraArguments: ["-cloudfull-access=monthly", "-cloudfull-debug-cancel-alert"])
        XCTAssertNotNil(centeredPage(timeout: 20))
        // The alert shows when Settings appears.
        let navButton = element("chin_nav_button")
        XCTAssertTrue(navButton.waitForExistence(timeout: 10), "chin_nav_button not found")
        navButton.tap()
        let tab = element("chin_nav_settings")
        XCTAssertTrue(tab.waitForExistence(timeout: 5), "chin_nav_settings not found")
        tab.tap()
        let button = app.alerts.buttons["Cancel my plan"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 15), "the cancel-monthly alert did not show")
        button.tap()
        XCTAssertTrue(element("manage_sheet_requested_1").waitForExistence(timeout: 5), "Manage Subscriptions was not requested after the alert closed")
        Thread.sleep(forTimeInterval: 2)
        shot("S1-manage-subscriptions")
    }
}
