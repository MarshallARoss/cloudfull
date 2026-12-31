//
//  StartPathUITests.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import XCTest

/// Walks a new person through both paths of the start test and through new B (1.3.15), and saves a picture of every
/// screen.
/// Run each test on a fresh install (uninstall the app first): the flow saves its state on the phone. The new B tests
/// also need iOS to have no answer about notifications, or screen 5 does not come.
/// Pictures go to `START_SHOTS_DIR` (default: the temporary folder).
/// `testPathB` needs a library with 10 or more videos that can be shrunk (shorter side 2160 px or more): with fewer,
/// the first open has no Shrinkable filter. Each run deletes one such video, so add more to the simulator in time
/// (`xcrun simctl addmedia`). `testNewBFilterTipWaitsForShrink` needs such videos too and puts one in the bin.
final class StartPathUITests: XCTestCase {

    private var app: XCUIApplication!
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let shots = ProcessInfo.processInfo.environment["START_SHOTS_DIR"]
        ?? NSTemporaryDirectory() + "start-path-shots"
    /// The made-up library and the savings path of the new B starts. A relaunch in the same test keeps them.
    private var library = "-cloudfull-savings-tier=2TB"
    private var variant = "pile"

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        try FileManager.default.createDirectory(atPath: shots, withIntermediateDirectories: true)
    }

    private func launch(_ path: String, fromStart: Bool, access: String = "none", more: [String] = []) {
        app.launchArguments = ["-cloudfull-start-path=\(path)", "-cloudfull-access=\(access)", "-cloudfull-savings=87", "-cloudfull-streak-off"]
            + (fromStart ? ["-cloudfull-onboarding-stage=photos"] : []) + more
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
        allowPhotos(allow)
    }

    /// The simulator has no Apple Account: StoreKit can put its sign-in box over the app, and the app waits behind it.
    private func seeBehindAppleSignIn(_ id: String, _ timeout: TimeInterval) {
        // By the start of the label: "Apple" and "Account" have a no-break space between them (U+00A0).
        let box = springboard.alerts.matching(NSPredicate(format: "label BEGINSWITH %@", "Sign in to Apple")).firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if box.exists {
                box.buttons["Cancel"].tap()
                _ = box.waitForNonExistence(timeout: 5)
            } else if element(id).waitForExistence(timeout: 2) {
                return
            }
        }
        see(id, 1)
    }

    /// Taps "Allow Full Access". iOS can miss a tap while its question still moves in: tap again, as a person does.
    private func allowPhotos(_ allow: XCUIElement) {
        guard allow.waitForExistence(timeout: 90) else { return XCTFail("no Photos question from iOS") }
        for _ in 0..<4 where allow.exists {
            allow.tap()
            if allow.waitForNonExistence(timeout: 5) { return }
        }
        XCTAssertFalse(allow.exists, "the Photos question did not go")
    }

    /// Notifications (Skip), "Keep the best", the numbers screen if it comes, then the price.
    private func walkToPrice(_ p: String, first: Int) {
        var n = first
        func next(_ name: String) {
            picture(String(format: "%@-%02d-%@", p, n, name))
            n += 1
        }
        // Screen 5 shows no button until the time wheel moved.
        let wheel = app.pickerWheels.firstMatch
        XCTAssertTrue(wheel.waitForExistence(timeout: 120), "no time wheel")
        waitUntilStill(wheel)
        next("notifications")
        moveWheel(wheel)
        see("onboarding_skip")
        next("notifications-time-picked")
        // The app ignores a tap while a screen slides in (seen on a very slow computer): tap again, as a person does.
        for _ in 0..<4 where !element("onboarding_subscribe_continue").exists {
            if element("onboarding_skip").exists { element("onboarding_skip").tap() }
            _ = element("onboarding_subscribe_continue").waitForExistence(timeout: 10)
        }
        see("onboarding_subscribe_continue")
        next("keep-the-best")
        element("onboarding_subscribe_continue").tap()
        let deadline = Date().addingTimeInterval(45)
        while Date() < deadline, !element("paywall_root").exists, !element("onboarding_savingsPay_button").exists {
            Thread.sleep(forTimeInterval: 0.5)
        }
        if element("onboarding_savingsPay_button").exists {
            next("savings-path")
            walkSavingsPath()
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
        see("start_tip_swipe")
        XCTAssertTrue(element("feed_filter_button").label.contains("active"),
                      "no Shrinkable filter at the first feed: the library needs 10 or more videos that can be shrunk")
        picture("B-10-swipe-tip", after: 4)
        for tip in ["keep", "share", "shrink", "delete", "filter", "bin"] { noTip(tip) }
        XCTAssertFalse(element("paywall_root").exists, "price on the feed")

        // The owner's rule: each time the app opens, the price comes again, with the close button.
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        app.activate()
        see("paywall_root", 20)
        picture("B-10b-price-on-open")
        XCTAssertTrue(element("paywall_close").exists, "the price on open has no close button")
        tap("paywall_close")

        see("rail_trash", 30)
        // The first swipe right after the price closed can be lost: wait until the price is gone, swipe, and swipe
        // one more time (never more) when the swipe tip is still up after 3 s.
        let priceGone = NSPredicate(format: "exists == false")
        wait(for: [XCTNSPredicateExpectation(predicate: priceGone, object: element("paywall_root"))], timeout: 15)
        app.swipeUp()
        if element("start_tip_swipe").waitForExistence(timeout: 3) {
            NSLog("START-NOTE first swipe lost")
            print("START-NOTE first swipe lost")
            app.swipeUp()
        }
        see("start_tip_share")
        see("start_tip_delete")
        noTip("keep")
        noTip("swipe")
        noTip("filter")
        picture("B-10c-rail-tips", after: 2)

        // An opening of the filter before its tip is up must not use the tip up (checked below).
        openAndCloseFilter("B-10d-early-filter-menu")
        see("start_tip_share")

        tap("rail_like")
        picture("B-11-after-keep")

        tap("rail_share")
        _ = element("ActivityListView").waitForExistence(timeout: 30)
        picture("B-12-share-sheet", after: 2)
        closeShareSheet()
        picture("B-13-after-share", after: 2)

        finishPathB()
    }

    /// A person of old B who comes back with the bin not emptied: the price with a close button, then the feed with the
    /// tips. It sets up its own start, so it does not need the install of an earlier test.
    func testPathBRest() {
        launch("B", fromStart: false, more: ["-cloudfull-start-reset", "-cloudfull-onboarding-stage=done"])
        allowPhotosIfAsked()
        tap("paywall_close", 60)
        XCTAssertTrue(element("paywall_root").waitForNonExistence(timeout: 15), "the price did not close")
        see("rail_trash", 60)
        see("start_tip_swipe")
        picture("B-13b-feed-again", after: 3)

        swipeToAVideoWithAllTools()
        for tip in ["share", "shrink", "delete"] { see("start_tip_\(tip)") }
        tap("rail_share")
        XCTAssertTrue(element("ActivityListView").waitForExistence(timeout: 30), "no share sheet")
        closeShareSheet()
        XCTAssertTrue(element("ActivityListView").waitForNonExistence(timeout: 10), "the share sheet did not close")
        noTip("share")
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

    // MARK: - New B (1.3.15)

    /// New B is Welcome, What it does, Allow access, "Keep the best", then the feed. No price before the first Empty
    /// Bin. After it: You cleared, Notifications, the savings path and a price with a close button, which comes again at
    /// each open for 48 hours, then has none.
    func testNewB() {
        walkNewBToPhotos()
        passKeepTheBest("N-04-keep-the-best", stay: 10)
        // The videos loaded behind the screen: no loader, not even while the screen fades.
        XCTAssertFalse(element("videos_loading").waitForExistence(timeout: 2), "the loader showed after Keep the best")

        see("rail_trash", 90)
        see("start_tip_swipe")
        XCTAssertFalse(element("onboarding_title_walkthrough").exists, "new B showed the tutorial")
        picture("N-04b-first-feed", after: 3)
        noPrice(40, "a price on the first feed")

        leaveAndReturn()
        noPrice(8, "a price at a later open before the bin")
        picture("N-05-return-no-price")

        putAVideoInTheBin()
        emptyTheBin("N-06")
        noPrice(1, "a price over You cleared")
        keepGoing("N-08")
        passNotifications("N-09")
        walkTailToPrice("N-10", ["savingsPay", "savingsGoal", "savingsAmount", "savingsPile"])
        seePrice("$9.99")
        XCTAssertTrue(element("paywall_close").exists, "the price after the bin has no close button")
        closePrice()
        see("rail_trash", 30)
        noPrice(3, "a second price in the same open")
        leaveAndReturn()
        see("paywall_close", 30)
        picture("N-12-price-on-open", after: 3)
        closePrice()

        app.terminate()
        launchNewB()
        see("paywall_close", 90)
        picture("N-13-relaunch-price", after: 3)
        XCTAssertFalse(element("onboarding_title_notifications").exists, "the screens after the bin came again")

        app.terminate()
        launchNewB(more: ["-cloudfull-start-48h-over"])
        see("paywall_root", 90)
        picture("N-14-after-48h", after: 3)
        XCTAssertFalse(element("paywall_close").exists, "after 48 hours the price has a close button")
    }

    /// Continue on "Keep the best" at once, before the videos are counted: the feed opens, with or without the loader,
    /// and it works.
    func testNewBFastTap() {
        walkNewBToPhotos()
        passKeepTheBest()

        see("rail_trash", 90)
        XCTAssertTrue(element("videos_loading").waitForNonExistence(timeout: 30), "the loader stays")
        see("start_tip_swipe")
        let delete = element("rail_trash")
        let deadline = Date().addingTimeInterval(30)   // the button stays off until the video is loaded
        while Date() < deadline, !delete.isEnabled { Thread.sleep(forTimeInterval: 0.5) }
        XCTAssertTrue(delete.isEnabled, "no video with Delete on")
        // The first swipe can be lost: one more (never more) when the swipe tip is still up.
        app.swipeUp()
        if !element("start_tip_swipe").waitForNonExistence(timeout: 3) { app.swipeUp() }
        noTip("swipe")
        XCTAssertFalse(element("onboarding_title_subscribe").exists, "Keep the best stayed")
        noPrice(3, "a price on the first feed")
        picture("Q-01-feed-after-fast-tap", after: 0)
    }

    /// The app is ended on each screen after the first Empty Bin: the next start is on the same screen, and on a later
    /// screen of the savings path it is back at the first one.
    func testNewBTailKills() {
        library = "-cloudfull-savings-tier=12TB"
        variant = "chat"
        launchNewB(first: ["-cloudfull-start-tail"])
        allowPhotosIfAsked()
        see("onboarding_title_notifications", 60)
        noPrice(3, "a price over screen 5")
        // A short drag that falls back to 9:00 is a move too: the buttons come.
        let wheel = app.pickerWheels.element(boundBy: 0)
        XCTAssertTrue(wheel.waitForExistence(timeout: 30), "no time wheel")
        let middle = wheel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -14)))
        see("onboarding_skip", 5)
        picture("K-05-short-drag")

        relaunchNewB()
        see("onboarding_title_notifications", 60)
        picture("K-05-again")
        noPrice(3, "a price over screen 5 after a kill")
        passNotifications("K-05")
        see("onboarding_savingsPay_button", 45)

        relaunchNewB()
        see("onboarding_savingsPay_button", 60)
        picture("K-06-again")
        noPrice(3, "a price over the first savings screen after a kill")
        tapAway("onboarding_savingsPay_button")
        see("onboarding_savingsGoal_button")

        relaunchNewB()
        see("onboarding_savingsPay_button", 60)
        picture("K-07-back-to-the-first")
        noPrice(3, "a price after a kill on the second savings screen")
        XCTAssertFalse(element("onboarding_title_subscribe").exists, "Keep the best after Notifications")
        walkTailToPrice("K", ["savingsPay", "savingsGoal", "savingsChat"])
        seePrice("$59.99")
        XCTAssertTrue(element("paywall_close").exists, "the price at the end has no close button")

        relaunchNewB()
        seeBehindAppleSignIn("paywall_root", 90)
        picture("K-08-again", after: 3)
        XCTAssertTrue(element("paywall_close").exists, "after a kill on the price it has no close button")
        XCTAssertFalse(element("onboarding_title_subscribe").exists, "Keep the best after Notifications")
    }

    /// After 48 hours with the bin not emptied, the price has no close button: at a start, and at a return with the bin
    /// open. After the price behind the bin, its close button goes 48 hours later.
    func testNewB48h() {
        library = "-cloudfull-savings=187"   // no screen of this test is on the savings path
        launchNewB(first: ["-cloudfull-onboarding-stage=feed", "-cloudfull-start-48h-over"])
        allowPhotosIfAsked()
        see("paywall_root", 90)
        picture("H-01-price-at-start", after: 3)
        XCTAssertFalse(element("paywall_close").exists, "after 48 hours the price has a close button")

        relaunchNewB()
        see("paywall_root", 90)
        XCTAssertFalse(element("paywall_close").exists, "the close button came back at the next start")
        app.terminate()

        // The 48 hours end while the app is away, with the bin open.
        launchNewB(first: ["-cloudfull-onboarding-stage=feed", "-cloudfull-start-48h-in=60"])
        // Taken after the launch: the app counts the 60 seconds from its own start, which can be late on a busy Mac.
        let started = Date()
        allowPhotosIfAsked()
        see("rail_trash", 90)
        noPrice(3, "a price before the 48 hours ended")
        putAVideoInTheBin()
        tap("bin_open")
        see("trash_empty")
        noPrice(1, "a price over the bin")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: max(2, 65 - Date().timeIntervalSince(started)))
        app.activate()
        see("paywall_root", 30)
        picture("H-02-price-at-return", after: 3)
        XCTAssertFalse(element("paywall_close").exists, "after 48 hours the price has a close button")
        XCTAssertTrue(element("trash_empty").waitForNonExistence(timeout: 10), "the bin is still under the price")
        app.terminate()

        // The same after the price behind the bin.
        launchNewB(first: ["-cloudfull-start-tail", "-cloudfull-onboarding-stage=done", "-cloudfull-start-48h-in=60"])
        let priced = Date()
        allowPhotosIfAsked()
        see("paywall_close", 90)
        picture("H-03-price-with-close", after: 3)
        closePrice()
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: max(2, 65 - Date().timeIntervalSince(priced)))
        app.activate()
        see("paywall_root", 30)
        picture("H-04-price-after-48h", after: 3)
        XCTAssertFalse(element("paywall_close").exists, "48 hours after the price behind the bin it has a close button")

        relaunchNewB()
        see("paywall_root", 90)
        XCTAssertFalse(element("paywall_close").exists, "the close button came back at the next start")
    }

    /// A library of 200 GB or less has no savings path: after Notifications comes the price.
    func testNewBSmallLibraryGoesStraightToThePrice() {
        library = "-cloudfull-savings=187"
        launchNewB(first: ["-cloudfull-start-tail"])
        allowPhotosIfAsked()
        passNotifications("S-05")
        see("paywall_root", 45)
        XCTAssertFalse(element("onboarding_title_subscribe").exists, "Keep the best after Notifications")
        seePrice("$9.99")
        picture("S-06-price", after: 3)
        let savings = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'onboarding_savings'")).firstMatch
        XCTAssertFalse(savings.exists, "a savings screen for a small library")
    }

    /// The Photos tab: one photo in the bin is enough for its Bin tip, so this is a short way to the screens after the
    /// first Empty Bin.
    func testNewBPhotosTab() {
        launchNewB(first: ["-cloudfull-onboarding-stage=feed"])
        allowPhotosIfAsked()
        see("rail_trash", 90)
        tap("chin_nav_button")
        tap("chin_nav_photos", 10)
        let delete = element("photo_rail_trash")
        see("photo_rail_trash", 60)
        for _ in 0..<6 where !delete.isEnabled {
            app.swipeUp()
            Thread.sleep(forTimeInterval: 2)
        }
        XCTAssertTrue(delete.isEnabled, "no photo with Delete on")
        delete.tap()
        closeDailyCard()
        see("start_tip_bin", 10)
        picture("T-01-bin-tip", after: 2)
        emptyTheBin("T-02")
        keepGoing("T-04")
        see("onboarding_title_notifications")
        picture("T-05-notifications", after: 2)
        noPrice(1, "a price over screen 5")
    }

    /// A person with a plan sees You cleared and Notifications, then the feed: no savings path, no price. Their next Empty Bin has
    /// Share, which works from the full screen.
    func testNewBPayer() {
        launchNewB(access: "trial", first: ["-cloudfull-onboarding-stage=feed"])
        allowPhotosIfAsked()
        see("rail_trash", 90)
        noPrice(5, "a price for a person with a plan")
        leaveAndReturn()
        noPrice(5, "a price for a person with a plan at a return")

        putAVideoInTheBin()
        emptyTheBin("P-01")
        keepGoing("P-03")
        passNotifications("P-04")
        XCTAssertFalse(element("onboarding_title_subscribe").waitForExistence(timeout: 3), "Keep the best after Notifications")
        see("rail_trash", 30)
        noPrice(5, "a price after the screens of a payer")

        putAVideoInTheBin()
        emptyTheBin("P-05")
        tap("cleared_share")
        XCTAssertTrue(element("ActivityListView").waitForExistence(timeout: 30), "no share sheet over You cleared")
        picture("P-07-share", after: 2)
        closeShareSheet()
        see("start_cleared")
        keepGoing("P-08")
        XCTAssertFalse(element("onboarding_title_notifications").waitForExistence(timeout: 3), "screen 5 came again")
        see("rail_trash", 30)
    }

    /// Photos denied: the photo gate, and no price at any open.
    func testNewBDenied() {
        app.resetAuthorizationStatus(for: .photos)
        launchNewB(first: ["-cloudfull-onboarding-stage=photos"])
        for id in ["onboarding_title_welcome", "onboarding_title_whatItDoes", "onboarding_title_allowAccess"] {
            see(id)
            tapContinue()
        }
        let deny = springboard.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Don'")).firstMatch
        if deny.waitForExistence(timeout: 90) { deny.tap() } else { XCTFail("no Photos question from iOS") }
        see("permission_denied_settings", 30)
        picture("D-01-denied")
        noPrice(10, "a price with Photos denied")
        leaveAndReturn()
        see("permission_denied_settings", 30)
        noPrice(10, "a price with Photos denied at a return")
        relaunchNewB()
        see("permission_denied_settings", 30)
        noPrice(8, "a price with Photos denied at a start")
        app.resetAuthorizationStatus(for: .photos)   // the next test can be asked again
    }

    /// Delete with Shrink not used yet does not bring the filter tip: the video in the bin cannot be shrunk, and the
    /// next one still has its Shrink tip.
    func testNewBFilterTipWaitsForShrink() {
        launchNewB(first: ["-cloudfull-onboarding-stage=feed"])
        allowPhotosIfAsked()
        see("rail_trash", 90)
        see("start_tip_swipe")
        swipeToTwoVideosWithAllTools()   // the one to delete, and the one that follows it
        see("start_tip_share")
        see("start_tip_shrink")
        see("start_tip_delete")

        tap("rail_share")
        XCTAssertTrue(element("ActivityListView").waitForExistence(timeout: 30), "no share sheet")
        picture("F-01-share-sheet", after: 2)
        closeShareSheet()
        XCTAssertTrue(element("ActivityListView").waitForNonExistence(timeout: 10), "the share sheet did not close")
        noTip("share")
        see("start_tip_shrink")

        let delete = element("rail_trash")
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline, !delete.isEnabled { Thread.sleep(forTimeInterval: 0.5) }
        XCTAssertTrue(delete.isEnabled, "no video with Delete on")
        delete.tap()
        XCTAssertFalse(element("start_tip_filter").waitForExistence(timeout: 3), "the filter tip came before Shrink's turn")
        picture("F-02-after-delete", after: 0)
        closeDailyCard()
        see("start_tip_shrink")
        noTip("filter")
        picture("F-03-shrink-tip")
    }

    /// `first`: the first launch of a test. It forgets the start and the saved price of this install, then these
    /// arguments set it up.
    /// `more`: arguments for a start that forgets nothing.
    private func launchNewB(access: String = "none", first: [String]? = nil, more: [String] = []) {
        app.launchArguments = ["-cloudfull-start-path=newB", "-cloudfull-access=\(access)", library,
                               "-cloudfull-savings-variant=\(variant)", "-cloudfull-streak-off"]
            + (first.map { ["-cloudfull-start-reset", "-cloudfull-savings-reset"] + $0 } ?? []) + more
        app.launch()
    }

    /// A new person of new B: Welcome, What it does, Allow access and the Photos question.
    private func walkNewBToPhotos() {
        app.resetAuthorizationStatus(for: .photos)
        launchNewB(first: ["-cloudfull-onboarding-stage=photos"])
        for (id, name) in [("onboarding_title_welcome", "01-welcome"),
                           ("onboarding_title_whatItDoes", "02-what-it-does"),
                           ("onboarding_title_allowAccess", "03-allow-access")] {
            see(id)
            picture("N-\(name)")
            tapContinue()
        }
        allowPhotos(springboard.buttons["Allow Full Access"])
    }

    /// "Keep the best" comes right after the Photos answer of new B, with one button, "Continue". `stay`: the time on
    /// the screen before the tap, then one tap must do it. With no `stay` the tap comes at once.
    private func passKeepTheBest(_ name: String? = nil, stay: TimeInterval = 0) {
        see("onboarding_title_subscribe")
        XCTAssertFalse(element("onboarding_title_notifications").exists, "Notifications before Keep the best")
        let button = element("onboarding_subscribe_continue")
        see("onboarding_subscribe_continue")
        XCTAssertEqual(button.label, "Continue")
        if stay > 0 {
            Thread.sleep(forTimeInterval: stay)
            if let name { picture(name, after: 0) }
        }
        button.tap()
        // The app ignores a tap while a screen slides in: at once means tap again, as a person does.
        if stay == 0 {
            for _ in 0..<3 where !button.waitForNonExistence(timeout: 2) {
                if button.exists { button.tap() }
            }
        }
        XCTAssertTrue(button.waitForNonExistence(timeout: 10), "Keep the best did not go")
    }

    /// Taps a button until it is gone: the app ignores a tap while a screen slides in, so tap again, as a person does.
    private func tapAway(_ id: String) {
        let button = element(id)
        for _ in 0..<4 where button.exists {
            button.tap()
            _ = button.waitForNonExistence(timeout: 10)
        }
    }

    private func relaunchNewB() {
        app.terminate()
        launchNewB()
    }

    /// Photos is not decided on this simulator: "Allow access" and the iOS question.
    private func allowPhotosIfAsked() {
        guard element("onboarding_title_allowAccess").waitForExistence(timeout: 5) else { return }
        tapContinue()
        let allow = springboard.buttons["Allow Full Access"]
        allowPhotos(allow)
    }

    private func noPrice(_ seconds: TimeInterval, _ why: String) {
        XCTAssertFalse(element("paywall_root").waitForExistence(timeout: seconds), why)
    }

    private func closePrice() {
        tap("paywall_close")
        XCTAssertTrue(element("paywall_root").waitForNonExistence(timeout: 15), "the price did not close")
    }

    private func leaveAndReturn() {
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        app.activate()
    }

    private func putAVideoInTheBin() {
        see("rail_trash", 90)
        let delete = element("rail_trash")
        for _ in 0..<6 {
            let deadline = Date().addingTimeInterval(8)   // the button stays off until the video is loaded
            while Date() < deadline, !delete.isEnabled { Thread.sleep(forTimeInterval: 0.5) }
            if delete.isEnabled { break }
            app.swipeUp()
            Thread.sleep(forTimeInterval: 2)
            closeDailyCard()
        }
        XCTAssertTrue(delete.isEnabled, "no video with Delete on")
        delete.tap()
        Thread.sleep(forTimeInterval: 2)
        closeDailyCard()
    }

    /// Opens the bin, taps Empty Bin, answers iOS, and waits for "You cleared".
    private func emptyTheBin(_ name: String) {
        tap("bin_open")
        see("trash_empty")
        picture("\(name)-a-bin")
        element("trash_empty").tap()
        let delete = springboard.buttons["Delete"]
        if delete.waitForExistence(timeout: 20) { delete.tap() } else { XCTFail("no iOS Delete question") }
        see("start_cleared", 45)
        picture("\(name)-b-you-cleared", after: 2)
    }

    /// Keep going: "You cleared" and the bin go together. The first pictures are taken while they close.
    private func keepGoing(_ name: String) {
        tap("start_cleared_continue")
        for i in 1...3 { picture("\(name)-closing-\(i)", after: 0) }
        XCTAssertTrue(element("start_cleared").waitForNonExistence(timeout: 10), "You cleared did not close")
        XCTAssertTrue(app.navigationBars["Bin"].waitForNonExistence(timeout: 10), "the bin did not close")
    }

    /// Screen 5: no button before the wheel moved, then "I like overpaying. Skip".
    private func passNotifications(_ name: String) {
        see("onboarding_title_notifications", 60)
        let wheel = app.pickerWheels.element(boundBy: 0)
        XCTAssertTrue(wheel.waitForExistence(timeout: 30), "no time wheel")
        XCTAssertFalse(element("onboarding_skip").exists, "a button before the wheel moved")
        picture("\(name)-notifications")
        moveWheel(wheel)
        see("onboarding_skip")
        picture("\(name)-notifications-time-picked")
        // The app ignores a tap while a screen slides in: tap again, as a person does.
        for _ in 0..<4 where element("onboarding_skip").exists {
            element("onboarding_skip").tap()
            _ = element("onboarding_skip").waitForNonExistence(timeout: 10)
        }
        XCTAssertFalse(element("onboarding_skip").exists, "screen 5 did not go")
    }

    /// Drags the hour wheel from its middle, as a finger does, and proves that the time changed. (`swipeUp()` on the
    /// wheel element does not reach the wheel of this screen: the time and the buttons stayed as before.)
    /// One more drag, never two, when the hour stayed; the note in the log says so.
    private func moveWheel(_ wheel: XCUIElement) {
        waitUntilStill(wheel)
        let before = wheel.value as? String
        for drag in 1...2 {
            let middle = wheel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -90)),
                         withVelocity: .slow, thenHoldForDuration: 0.1)
            let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", before ?? ""), object: wheel)
            if XCTWaiter().wait(for: [changed], timeout: 10) == .completed { return }
            print("START-NOTE drag \(drag) did not move the hour wheel")
        }
        XCTFail("the time wheel did not move: \(before ?? "?")")
    }

    /// Screen 5 stands still: its title is in the middle and the wheel has the same place twice. The wheel can be found
    /// while its screen still slides in after "Allow access"; a drag at the hour wheel then lands on the minute wheel.
    private func waitUntilStill(_ wheel: XCUIElement) {
        let title = element("onboarding_title_notifications")
        let deadline = Date().addingTimeInterval(20)
        var last = CGRect.null
        while Date() < deadline {
            let now = wheel.frame
            if now == last, abs(title.frame.midX - app.frame.midX) < 2 { return }
            last = now
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTFail("screen 5 did not come to rest")
    }

    /// Taps through the savings path. Its two variants have three or four screens, one button each.
    private func walkSavingsPath() {
        let button = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'onboarding_savings'")).firstMatch
        for _ in 0..<8 where button.waitForExistence(timeout: 3) {
            button.tap()
            Thread.sleep(forTimeInterval: 1)   // the app ignores a tap while a screen slides in
        }
    }

    /// After Notifications: these screens of the savings path, in this order, then the price. No "Keep the best".
    private func walkTailToPrice(_ name: String, _ screens: [String]) {
        for (i, screen) in screens.enumerated() {
            see("onboarding_\(screen)_button", 45)
            XCTAssertFalse(element("onboarding_title_subscribe").exists, "Keep the best after Notifications")
            picture("\(name)-\(i + 1)-\(screen)")
            tapAway("onboarding_\(screen)_button")
        }
        see("paywall_root", 45)
        picture("\(name)-price", after: 3)
    }

    private func seePrice(_ price: String) {
        let text = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", price)).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 30), "the price screen does not show \(price)")
    }

    private func noTip(_ tip: String) {
        XCTAssertTrue(element("start_tip_\(tip)").waitForNonExistence(timeout: 5), "the \(tip) tip is on screen")
    }

    /// Swipes on until the video on screen is one that can be shrunk and deleted: both are off on a kept video.
    private func swipeToAVideoWithAllTools() {
        let delete = element("rail_trash")
        let shrink = element("rail_shrink")
        for _ in 0..<20 {   // with no Shrinkable filter the next such video can be some pages away
            app.swipeUp()
            Thread.sleep(forTimeInterval: 2)
            closeDailyCard()
            let deadline = Date().addingTimeInterval(8)   // the buttons stay off until the video is loaded
            while Date() < deadline {
                if delete.exists, delete.isEnabled, shrink.exists, shrink.isEnabled { return }
                Thread.sleep(forTimeInterval: 0.5)
            }
        }
        XCTFail("no video with Shrink and Delete on after 20 swipes")
    }

    /// Stops on a video with all tools whose next video has them too. A video that is too small to shrink does not
    /// hold up the filter tip, so the video that comes after a Delete must be one that can be shrunk.
    private func swipeToTwoVideosWithAllTools() {
        let delete = element("rail_trash")
        let shrink = element("rail_shrink")
        var before = false
        for _ in 0..<20 {
            app.swipeUp()
            Thread.sleep(forTimeInterval: 2)
            closeDailyCard()
            var all = false
            let deadline = Date().addingTimeInterval(8)   // the buttons stay off until the video is loaded
            while !all, Date() < deadline {
                all = delete.exists && delete.isEnabled && shrink.exists && shrink.isEnabled
                if !all { Thread.sleep(forTimeInterval: 0.5) }
            }
            if all, before {
                app.swipeDown()
                Thread.sleep(forTimeInterval: 2)
                closeDailyCard()
                return
            }
            before = all
        }
        XCTFail("no two videos with Shrink and Delete on, one after the other, in 20 swipes")
    }

    /// Opens the filter menu and closes it with a tap outside, with no choice.
    private func openAndCloseFilter(_ name: String) {
        tap("feed_filter_button")
        let newest = app.buttons["Newest first"].firstMatch   // iOS drops the identifiers of menu rows
        XCTAssertTrue(newest.waitForExistence(timeout: 8), "no Newest first in the filter menu")
        picture(name)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.7)).tap()
        XCTAssertTrue(newest.waitForNonExistence(timeout: 8), "the filter menu did not close")
    }

    /// Drags the share sheet down. The sheet comes up tall and empty, then iOS fills in its rows and moves it to its
    /// final height. A drag before that does not close it, so wait for the rows and for a frame that does not move.
    /// One more drag (never more) when the sheet is still up after 5 s.
    private func closeShareSheet() {
        let sheet = element("ActivityListView")
        _ = app.cells["actionGroupCell"].firstMatch.waitForExistence(timeout: 20)
        var last = CGRect.null
        for _ in 0..<20 {
            let now = sheet.exists ? sheet.frame : .null
            if !now.isNull, now == last { break }
            last = now
            Thread.sleep(forTimeInterval: 0.5)
        }
        for drag in 1...2 {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62))
            from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.99)))
            if sheet.waitForNonExistence(timeout: 5) { return }
            print("START-NOTE drag \(drag) did not close the share sheet")
        }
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
        swipeToAVideoWithAllTools()   // the video before this one is kept, and Delete is off on a kept video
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
        see("start_tip_filter")
        noTip("bin")
        picture("B-17-filter-tip", after: 2)

        // Open the filter at its tip and close it with a tap outside, with no choice: the bin tip comes.
        openAndCloseFilter("B-18-filter-menu")
        see("start_tip_bin", 10)
        noTip("filter")
        picture("B-19-bin-tip", after: 2)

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
