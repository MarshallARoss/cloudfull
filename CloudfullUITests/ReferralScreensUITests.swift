//
//  ReferralScreensUITests.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import XCTest

/// A picture of each referral full screen (`-cloudfull-referral=<screen number>`, fixed data), and one run of the
/// real queue: a gift that is due comes up over the feed.
///
/// `TEST_RUNNER_REFERRAL_SHOTS_DIR` takes the pictures. `TEST_RUNNER_REFERRAL_SCREENS` ("3,35") picks the screens,
/// `TEST_RUNNER_REFERRAL_SUFFIX` names a layout run, `TEST_RUNNER_REFERRAL_EXTRA_ARGS` adds launch arguments
/// (the text size, a language), split on spaces.
final class ReferralScreensUITests: FeedUITestCase {

    private let environment = ProcessInfo.processInfo.environment

    private var shots: String { environment["REFERRAL_SHOTS_DIR"] ?? NSTemporaryDirectory() + "referral-shots" }

    /// The screen number and the identifier of what it must show.
    private let screens: [(number: String, id: String)] = [
        ("1", "paywall_root"), ("15", "paywall_root"), ("3", "referral_gift"), ("7", "referral_gift"), ("10", "referral_share"), ("12", "referral_share"),
        ("13", "referral_share"), ("23", "referral_already"), ("29", "referral_reward"), ("33", "referral_share"),
        ("35", "referral_reward"), ("37", "referral_share"), ("39", "referral_added"), ("40", "referral_reward"),
        ("41", "referral_reward"), ("41b", "referral_reward"), ("42", "referral_share"), ("43", "referral_push_ask"),
        ("43L", "referral_push_ask"),
        ("N2", "referral_reward"), ("N3", "referral_reward"),
    ]

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    func testScreenPictures() throws {
        continueAfterFailure = true
        try FileManager.default.createDirectory(atPath: shots, withIntermediateDirectories: true)
        let wanted = environment["REFERRAL_SCREENS"].flatMap { list in
            list.isEmpty ? nil : list.split(separator: ",").map(String.init)
        }
        let suffix = environment["REFERRAL_SUFFIX"] ?? ""
        let extra = (environment["REFERRAL_EXTRA_ARGS"] ?? "").split(separator: " ").map(String.init)
        for screen in screens where wanted?.contains(screen.number) ?? true {
            if app.state != .notRunning { app.terminate() }
            app.launchArguments = ["-cloudfull-access=monthly", "-cloudfull-streak-off",
                                   "-cloudfull-referral=\(screen.number)"] + extra
            app.launch()
            let found = element(screen.id).waitForExistence(timeout: 60)
            XCTAssertTrue(found, "screen \(screen.number): no \(screen.id)")
            // The gift box plays once.
            let wait = environment["REFERRAL_WAIT"].flatMap(Double.init)
            Thread.sleep(forTimeInterval: wait ?? (screen.id == "referral_gift" ? 3.5 : 1.2))
            let data = XCUIScreen.main.screenshot().pngRepresentation
            try data.write(to: URL(fileURLWithPath: "\(shots)/\(screen.number)\(suffix).png"))
            let title = screen.id == "paywall_root" ? "paywall_title" : "referral_title"
            XCTAssertTrue(element(title).exists, "screen \(screen.number): no title")
        }
    }

    /// Screen 41b at the largest text size on a 375 x 667 phone: the content scrolls, and a long pull down from its top still closes it.
    /// A pull that starts further down only scrolls.
    func testRewardSwipeAtTheLargestText() throws {
        launch(resettingState: true, extraArguments: [
            "-cloudfull-access=monthly", "-cloudfull-referral=41b",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ])
        let screen = element("referral_reward")
        XCTAssertTrue(screen.waitForExistence(timeout: 60), "no reward screen")
        let title = element("referral_title")
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        let atTop = title.frame.minY
        func drag(from: CGFloat, to: CGFloat) {
            let window = app.windows.firstMatch
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
                .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to)),
                       withVelocity: .slow, thenHoldForDuration: 0.1)
            Thread.sleep(forTimeInterval: 1)
        }
        drag(from: 0.6, to: 0.2)
        try XCTSkipIf(title.frame.minY > atTop - 20, "the content fits this phone: run on a 375 x 667 one")
        // Starts under the top: the content only goes back.
        drag(from: 0.2, to: 0.6)
        XCTAssertTrue(screen.exists, "a pull that started further down closed the screen")
        drag(from: 0.5, to: 0.5)
        drag(from: 0.15, to: 0.6)
        XCTAssertTrue(screen.waitForNonExistence(timeout: 10), "the pull down from the top did not close the screen")
    }

    /// The clock is dark on each sky screen and light again on the dark Settings: a picture of each step. The test
    /// opens the share screen with a tap, as a person does.
    func testStatusBarFromSettings() throws {
        launch(resettingState: true, extraArguments: [
            "-cloudfull-access=monthly", "-cloudfull-referral-on", "-cloudfull-server=fake", "-cloudfull-referral-reset",
        ])
        try FileManager.default.createDirectory(atPath: shots, withIntermediateDirectories: true)
        func shot(_ name: String) throws {
            Thread.sleep(forTimeInterval: 1.5)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: URL(fileURLWithPath: "\(shots)/status-\(name).png"))
        }
        XCTAssertTrue(element("chin_nav_button").waitForExistence(timeout: 90))
        element("chin_nav_button").tap()
        XCTAssertTrue(element("chin_nav_settings").waitForExistence(timeout: 5))
        element("chin_nav_settings").tap()
        XCTAssertTrue(element("referral_settings_gift").waitForExistence(timeout: 10))
        try shot("1-settings")
        element("referral_settings_gift").tap()
        XCTAssertTrue(element("referral_share").waitForExistence(timeout: 10))
        try shot("2-share")
        // The middle, as a finger does: over Settings `tap()` can pick a corner outside the round button.
        element("referral_skip").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(element("referral_share").waitForNonExistence(timeout: 10))
        try shot("3-settings-again")
    }

    /// The delete link, from a cold start, with the fake server: Cancel keeps the link of this phone, Delete removes
    /// it with no error. Settings shows no code, so the phone's own link tells which of the two it is: it opens the
    /// share screen while the code is saved, and "You already have Cloudfull" after.
    func testDeleteLink() throws {
        continueAfterFailure = false
        let base = ["-cloudfull-access=monthly", "-cloudfull-referral-on", "-cloudfull-server=fake"]
        func start(_ link: String) {
            app.terminate()
            launch(resettingState: false,
                   extraArguments: base + ["-cloudfull-open-link=https://get.cloudfull.app/\(link)"])
        }
        // The fake server's code, made by a tap on "Share my link".
        launch(resettingState: true, extraArguments: base + ["-cloudfull-referral-reset"])
        XCTAssertTrue(element("chin_nav_button").waitForExistence(timeout: 90))
        element("chin_nav_button").tap()
        XCTAssertTrue(element("chin_nav_settings").waitForExistence(timeout: 5))
        element("chin_nav_settings").tap()
        XCTAssertTrue(element("referral_settings_gift").waitForExistence(timeout: 10))
        element("referral_settings_gift").tap()
        XCTAssertTrue(element("referral_share_link").waitForExistence(timeout: 10))
        element("referral_share_link").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        // The share sheet shows: the code is saved by then. The next start closes it.
        XCTAssertTrue(app.otherElements["ActivityListView"].firstMatch.waitForExistence(timeout: 45), "no share sheet")

        let alert = app.alerts["Delete your link?"]
        start("delete")
        XCTAssertTrue(alert.waitForExistence(timeout: 30), "no delete alert")
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5), "Cancel did not close the alert")

        start("f/TFAKECDE")
        XCTAssertTrue(element("referral_share").waitForExistence(timeout: 30), "after Cancel the link is gone")

        start("delete")
        XCTAssertTrue(alert.waitForExistence(timeout: 30), "no delete alert the second time")
        alert.buttons["Delete"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5), "Delete did not close the alert")
        // Our own full screens count as alerts too: they are left out.
        let other = app.alerts.matching(NSPredicate(format: "NOT (identifier BEGINSWITH 'referral_')")).firstMatch
        XCTAssertFalse(other.waitForExistence(timeout: 5), "the delete ended with an alert")

        start("f/TFAKECDE")
        if !element("referral_already").waitForExistence(timeout: 30) {
            XCTAssertFalse(element("referral_share").exists, "the share screen came: the code is still saved")
            XCTFail("no screen came")
        }
        XCTAssertFalse(element("referral_share").exists, "the share screen came: the code is still saved")
    }

    /// The whole path with the fake server: the switch is on, a gift is due, and the root layer shows it over the
    /// feed. "Skip free money" closes it.
    func testGiftDueComesUpOverTheFeed() throws {
        continueAfterFailure = false
        launch(resettingState: true, extraArguments: [
            "-cloudfull-access=monthly", "-cloudfull-referral-on", "-cloudfull-server=fake",
            "-cloudfull-referral-gift-due",
        ])
        XCTAssertTrue(element("referral_gift").waitForExistence(timeout: 90), "the gift screen did not come up")
        XCTAssertTrue(element("referral_share_link").exists)
        // The gift box plays once.
        Thread.sleep(forTimeInterval: 3.5)
        try FileManager.default.createDirectory(atPath: shots, withIntermediateDirectories: true)
        try XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: "\(shots)/gift-live.png"))
        let rail = app.buttons["rail_trash"]
        NSLog("REFERRAL-RAIL exists %d hittable %d", rail.exists ? 1 : 0, rail.exists && rail.isHittable ? 1 : 0)
        element("referral_skip").tap()
        XCTAssertTrue(element("referral_gift").waitForNonExistence(timeout: 10))
        XCTAssertTrue(element("rail_trash").waitForExistence(timeout: 30))
    }
}
