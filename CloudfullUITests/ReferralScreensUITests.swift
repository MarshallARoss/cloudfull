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
        ("3", "referral_gift"), ("7", "referral_gift"), ("10", "referral_share"), ("12", "referral_share"),
        ("13", "referral_share"), ("23", "referral_already"), ("29", "referral_reward"), ("33", "referral_share"),
        ("35", "referral_reward"), ("37", "referral_share"), ("39", "referral_added"), ("40", "referral_reward"),
        ("41", "referral_reward"), ("41b", "referral_reward"), ("42", "referral_share"), ("43", "referral_push_ask"),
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
            XCTAssertTrue(element("referral_title").exists, "screen \(screen.number): no title")
        }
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
