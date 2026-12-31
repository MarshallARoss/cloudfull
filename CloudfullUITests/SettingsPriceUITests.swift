//
//  SettingsPriceUITests.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import XCTest

/// The price from the Settings row (new B, no plan, before the first Empty Bin), and the tap on the streak message.
/// Run on a fresh install: the first test answers the Photos question of iOS.
final class SettingsPriceUITests: XCTestCase {

    private var app: XCUIApplication!
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func see(_ id: String, _ timeout: TimeInterval = 60) {
        XCTAssertTrue(element(id).waitForExistence(timeout: timeout), "not on screen: \(id)")
    }

    /// New B at the feed, no plan, bin never emptied.
    private func launch(_ more: [String]) {
        app.launchArguments = ["-cloudfull-start-path=newB", "-cloudfull-access=none", "-cloudfull-start-reset",
                               "-cloudfull-onboarding-stage=feed"] + more
        app.launch()
    }

    /// Answers "Allow access" and the iOS question when this is a fresh install, then waits for the feed. No fixed wait
    /// before it: the streak message of this launch stays only some seconds.
    private func waitForFeed() {
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline, !element("rail_trash").exists, !element("onboarding_title_allowAccess").exists {
            Thread.sleep(forTimeInterval: 0.3)
        }
        if element("onboarding_title_allowAccess").exists {
            app.buttons["Continue"].firstMatch.tap()
            let allow = springboard.buttons["Allow Full Access"]
            if allow.waitForExistence(timeout: 90) { allow.tap() } else { XCTFail("no Photos question from iOS") }
        }
        see("rail_trash", 90)
    }

    private func noPrice(_ seconds: TimeInterval, _ why: String) {
        XCTAssertFalse(element("paywall_root").waitForExistence(timeout: seconds), why)
    }

    func testPriceFromSettingsBeforeTheBin() {
        launch(["-cloudfull-streak-off"])
        waitForFeed()
        noPrice(5, "a price on its own before the bin")
        element("chin_nav_button").tap()
        see("chin_nav_settings", 10)
        Thread.sleep(forTimeInterval: 1)
        element("chin_nav_settings").tap()
        see("settings_root", 15)
        let row = element("settings_unlock")
        for _ in 0..<6 where !(row.exists && row.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(row.exists, "no Unlock row")
        row.tap()
        see("paywall_root", 20)
        see("paywall_close", 10)
        element("paywall_close").tap()
        XCTAssertTrue(element("paywall_root").waitForNonExistence(timeout: 15), "the price did not close")
        see("settings_root", 10)
        noPrice(8, "the price came up on its own after the close")
    }

    /// The steps of the App Review notes: each one-time price from the test row in Settings, then the savings screens.
    func testReviewerFindsAllThreePrices() {
        launch(["-cloudfull-streak-off", "-cloudfull-sandbox"])
        waitForFeed()
        element("chin_nav_button").tap()
        see("chin_nav_settings", 10)
        Thread.sleep(forTimeInterval: 1)
        element("chin_nav_settings").tap()
        see("settings_root", 15)
        let show = element("settings_test_show")
        for _ in 0..<6 where !(show.exists && show.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(show.exists, "no test rows")
        picture("R-1-rows")
        for (plan, price) in [("2 TB", "$9.99"), ("6 TB", "$29.99"), ("12 TB", "$59.99")] {
            choose(plan, in: "settings_test_plan")
            element("settings_unlock").tap()
            seePrice(price)
            picture("R-2-price-\(plan.prefix { $0 != " " })tb")
            closePrice()
        }
        for (version, screens) in [("Chat", ["Pay", "Goal", "Chat"]), ("Pile", ["Pay", "Goal", "Amount", "Pile"])] {
            choose(version, in: "settings_test_variant")
            show.tap()
            for screen in screens {
                see("onboarding_savings\(screen)_button", 15)
                picture("R-3-\(version)-\(screen)")
                element("onboarding_savings\(screen)_button").tap()
            }
            seePrice("$59.99")
            closePrice()
        }
    }

    private func choose(_ word: String, in row: String) {
        element(row).tap()
        let option = app.buttons[word].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 10), "no choice \(word)")
        option.tap()
        Thread.sleep(forTimeInterval: 1)
    }

    private func seePrice(_ price: String) {
        see("paywall_root", 20)
        let pay = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", price)).firstMatch
        XCTAssertTrue(pay.waitForExistence(timeout: 10), "the price screen does not show \(price)")
    }

    private func closePrice() {
        see("paywall_close", 10)
        element("paywall_close").tap()
        XCTAssertTrue(element("paywall_root").waitForNonExistence(timeout: 15), "the price did not close")
        see("settings_root", 10)
    }

    private func picture(_ name: String) {
        Thread.sleep(forTimeInterval: 2)
        guard let folder = ProcessInfo.processInfo.environment["START_SHOTS_DIR"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
    }

    func testTapOnTheStreakMessageOpensSettings() {
        launch(["-cloudfull-streak=5"])
        // A fresh install has no Photos yet; else the message is the first thing to wait for.
        if element("onboarding_title_allowAccess").waitForExistence(timeout: 2) { waitForFeed() }
        see("streak_pill", 30)
        element("streak_pill").tap()
        see("settings_root", 10)
        see("chin_nav_expanded", 10)
        XCTAssertTrue(element("streak_pill").waitForNonExistence(timeout: 3), "the message stayed")
    }
}
