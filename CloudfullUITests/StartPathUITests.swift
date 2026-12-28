//
//  StartPathUITests.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import XCTest

/// Walks a new person through both paths of the start test and saves a picture of every screen.
/// Run each test on a fresh install (uninstall the app first): the flow saves its state on the phone.
/// Pictures go to `START_SHOTS_DIR` (default: the temporary folder).
final class StartPathUITests: XCTestCase {

    private var app: XCUIApplication!
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let shots = ProcessInfo.processInfo.environment["START_SHOTS_DIR"]
        ?? NSTemporaryDirectory() + "start-path-shots"

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        try FileManager.default.createDirectory(atPath: shots, withIntermediateDirectories: true)
    }

    private func launch(_ path: String, fromStart: Bool, access: String = "none") {
        app.launchArguments = ["-cloudfull-start-path=\(path)", "-cloudfull-access=\(access)", "-cloudfull-savings=87"]
            + (fromStart ? ["-cloudfull-onboarding-stage=photos"] : [])
        app.launch()
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func picture(_ name: String, after seconds: TimeInterval = 1.5) {
        Thread.sleep(forTimeInterval: seconds)
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? data.write(to: URL(fileURLWithPath: "\(shots)/\(name).png"))
        NSLog("START-PICTURE %@", name)
    }

    @discardableResult
    private func see(_ id: String, _ timeout: TimeInterval = 30) -> Bool {
        let found = element(id).waitForExistence(timeout: timeout)
        XCTAssertTrue(found, "not on screen: \(id)")
        return found
    }

    private func tap(_ id: String, _ timeout: TimeInterval = 30) {
        if see(id, timeout) { element(id).tap() }
    }

    private func tapContinue() {
        let button = app.buttons["Continue"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 30), "no Continue")
        if button.exists { button.tap() }
    }

    /// Welcome, What it does, How it works, Allow access and the Photos question.
    private func walkToPhotos(_ p: String) {
        let screens = [("onboarding_title_welcome", "01-welcome"),
                       ("onboarding_title_whatItDoes", "02-what-it-does"),
                       ("onboarding_title", "03-how-it-works"),
                       ("onboarding_title_allowAccess", "04-allow-access")]
        for (id, name) in screens {
            see(id)
            picture("\(p)-\(name)")
            tapContinue()
        }
        let allow = springboard.buttons["Allow Full Access"]
        if allow.waitForExistence(timeout: 90) { allow.tap() } else { XCTFail("no Photos question from iOS") }
    }

    /// Notifications (Skip), "Keep the best", the numbers screen if it comes, then the price.
    private func walkToPrice(_ p: String, first: Int) {
        var n = first
        func next(_ name: String) {
            picture(String(format: "%@-%02d-%@", p, n, name))
            n += 1
        }
        see("onboarding_skip", 120)
        next("notifications")
        // The app ignores a tap while a screen slides in (seen on a very slow computer): tap again, as a person does.
        for _ in 0..<4 where !element("onboarding_subscribe_continue").exists {
            if element("onboarding_skip").exists { element("onboarding_skip").tap() }
            _ = element("onboarding_subscribe_continue").waitForExistence(timeout: 10)
        }
        see("onboarding_subscribe_continue")
        next("keep-the-best")
        element("onboarding_subscribe_continue").tap()
        let deadline = Date().addingTimeInterval(45)
        while Date() < deadline, !element("paywall_root").exists, !element("onboarding_savings_start").exists {
            Thread.sleep(forTimeInterval: 0.5)
        }
        if element("onboarding_savings_start").exists {
            next("numbers")
            element("onboarding_savings_start").tap()
        }
        see("paywall_root", 45)
        picture(String(format: "%@-%02d-price", p, n), after: 3)
    }

    func testPathA() {
        launch("A", fromStart: true)
        walkToPhotos("A")
        see("onboarding_title_walkthrough", 60)
        picture("A-05-tutorial-start", after: 1)
        picture("A-06-tutorial-middle", after: 4)
        picture("A-07-tutorial-later", after: 4)
        see("onboarding_walkthrough_continue", 120)
        picture("A-08-tutorial-end")
        element("onboarding_walkthrough_continue").tap()
        walkToPrice("A", first: 9)
        XCTAssertFalse(element("paywall_close").exists, "path A: the price has a close button")
    }

    func testPathB() {
        launch("B", fromStart: true)
        walkToPhotos("B")
        walkToPrice("B", first: 5)
        XCTAssertFalse(element("onboarding_title_walkthrough").exists, "path B showed the tutorial")
        tap("paywall_close")

        see("rail_trash", 60)
        picture("B-10-feed-tips", after: 4)
        XCTAssertFalse(element("paywall_root").exists, "price on the feed")

        // The owner's rule: each time the app opens, the price comes again, with the close button.
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        app.activate()
        see("paywall_root", 20)
        picture("B-10b-price-on-open")
        XCTAssertTrue(element("paywall_close").exists, "the price on open has no close button")
        tap("paywall_close")

        tap("rail_like")
        picture("B-11-after-keep")

        tap("rail_share")
        _ = element("ActivityListView").waitForExistence(timeout: 30)
        picture("B-12-share-sheet", after: 2)
        closeShareSheet()
        picture("B-13-after-share", after: 2)

        finishPathB()
    }

    /// Run after a stopped `testPathB`, on the same install: a person who comes back to the feed.
    func testPathBRest() {
        launch("B", fromStart: false)
        tap("paywall_close", 60)
        see("rail_trash", 60)
        picture("B-13b-feed-again", after: 3)
        finishPathB()
    }

    /// Run right after `testPathA`, on the same install. The hard price hides the feed, so the person has a trial now.
    func testFirstFilterA() { firstFilter("A") }
    func testFirstFilterB() { firstFilter("B") }

    /// The first open has Random and Shrinkable. Reset turns Shrinkable off, and a new start does not turn it on again.
    private func firstFilter(_ path: String) {
        func openMenu(_ name: String, shrinkable: Bool) {
            see("rail_trash", 90)
            let label = element("feed_filter_button").label
            XCTAssertEqual(label.contains("active"), shrinkable, "\(name): \(label)")
            tap("feed_filter_button")
            picture("\(path)-filter-\(name)")
        }
        launch(path, fromStart: false, access: "trial")
        openMenu("1-first-open", shrinkable: true)
        let reset = app.buttons["Reset"].firstMatch   // iOS drops the identifiers of menu rows
        for _ in 0..<4 where !(reset.exists && reset.isHittable) { app.collectionViews.firstMatch.swipeUp() }
        picture("\(path)-filter-1b-reset", after: 1)
        XCTAssertTrue(reset.isHittable, "no Reset in the menu")
        reset.tap()
        Thread.sleep(forTimeInterval: 2)
        openMenu("2-after-reset", shrinkable: false)
        app.terminate()
        launch(path, fromStart: false, access: "trial")
        openMenu("3-next-start", shrinkable: false)
    }

    /// Legacy, Lifetime, Monthly and trial people meet no price: at a start, and when they come back to the app.
    func testPayersSeeNoPrice() {
        for path in ["A", "B"] {
            for access in ["legacy", "lifetime", "monthly", "trial"] {
                launch(path, fromStart: false, access: access)
                see("rail_trash", 90)
                XCTAssertFalse(element("paywall_root").waitForExistence(timeout: 5), "\(path) \(access): price at a start")
                XCUIDevice.shared.press(.home)
                Thread.sleep(forTimeInterval: 1)
                app.activate()
                XCTAssertFalse(element("paywall_root").waitForExistence(timeout: 5), "\(path) \(access): price at a return")
                picture("payer-\(path)-\(access)", after: 0.5)
                app.terminate()
            }
        }
    }

    private func closeShareSheet() {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62))
        from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.99)))
    }

    /// The app's own question "Want a daily "On this day"?" can come over the feed at a later start of the app.
    private func closeDailyCard() {
        let notNow = app.buttons["Not now"].firstMatch
        if notNow.waitForExistence(timeout: 3) {
            picture("B-16b-daily-card", after: 0.5)
            notNow.tap()
        }
    }

    private func finishPathB() {
        app.swipeUp()   // the video before this one is kept, and Delete is off on a kept video
        Thread.sleep(forTimeInterval: 2)
        if element("rail_shrink").waitForExistence(timeout: 15) {
            element("rail_shrink").tap()
            picture("B-14-shrink-sheet", after: 3)
            tap("shrink_cancel")
            picture("B-15-after-shrink")
        } else {
            XCTFail("no Shrink button on this video")
        }

        tap("rail_trash")
        picture("B-16-after-delete", after: 2)
        closeDailyCard()

        app.swipeUp()
        closeDailyCard()
        picture("B-17-filter-tip", after: 2)

        tap("feed_filter_button")
        picture("B-18-filter-menu")
        var newest = element("feed_sort_datenewest")
        if !newest.waitForExistence(timeout: 8) { newest = app.buttons["Newest first"].firstMatch }
        XCTAssertTrue(newest.exists, "no Newest first in the filter menu")
        newest.tap()
        picture("B-19-bin-tip", after: 4)

        tap("bin_open")
        see("trash_empty")
        picture("B-20-bin-tap-empty", after: 2)
        element("trash_empty").tap()
        let delete = springboard.buttons["Delete"]
        if delete.waitForExistence(timeout: 20) {
            picture("B-21-ios-delete-question", after: 0.5)
            delete.tap()
        } else {
            XCTFail("no iOS Delete question")
        }
        see("start_cleared", 45)
        picture("B-22-you-cleared", after: 2)
        XCTAssertFalse(element("paywall_root").exists, "price over You cleared")
        tap("start_cleared_continue")

        see("paywall_root", 15)
        picture("B-23-hard-price", after: 3)
        XCTAssertFalse(element("paywall_close").exists, "the price after the bin has a close button")

        app.terminate()
        launch("B", fromStart: false)
        see("paywall_root", 90)
        picture("B-24-relaunch-price", after: 3)
        XCTAssertFalse(element("paywall_close").exists, "after relaunch the price has a close button")
        XCTAssertFalse(element("onboarding_title_welcome").exists, "after relaunch the onboarding came again")
    }
}
