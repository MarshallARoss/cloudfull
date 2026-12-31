//
//  StreakScreensUITests.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import XCTest

/// One walk through the screens of the next plan, the bin tip and the daily streak (1.3.15), with a picture of each.
/// The DEBUG launch arguments make each case: `-cloudfull-streak=`, `-cloudfull-streak-broken=`, `-cloudfull-nextplan=`,
/// `-cloudfull-bin-bytes=`. Pictures go to `STREAK_SHOTS_DIR` (the test runner gets it as `TEST_RUNNER_STREAK_SHOTS_DIR`).
/// The spec numbers are the numbers of the mock-up: 1 tip, 2 bin, 3 plan, 4 near goal, 5 small library, 6 reached,
/// 7 first day, 8 each day, 9 big day, 10 welcome back, 11 and 12 Settings.
final class StreakScreensUITests: XCTestCase {

    private var app: XCUIApplication!
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let shots = ProcessInfo.processInfo.environment["STREAK_SHOTS_DIR"]
        ?? NSTemporaryDirectory() + "streak-shots"

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        try FileManager.default.createDirectory(atPath: shots, withIntermediateDirectories: true)
    }

    private let base = ["-cloudfull-reset-deck-state", "-cloudfull-access=trial", "-cloudfull-savings=78",
                        "-cloudfull-savings-storefront=USA"]

    /// Arguments for a layout run (the largest text size, a small iPhone): `TEST_RUNNER_STREAK_EXTRA_ARGS`, split on spaces.
    private let layoutArguments = (ProcessInfo.processInfo.environment["STREAK_EXTRA_ARGS"] ?? "")
        .split(separator: " ").map(String.init)

    private let ax5Arguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]

    private func launch(_ extra: [String], ax5: Bool = false) {
        if app.state != .notRunning { app.terminate() }
        app.launchArguments = base + extra + layoutArguments + (ax5 ? ax5Arguments : [])
        app.launch()
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func picture(_ name: String, after seconds: TimeInterval = 1.0) {
        Thread.sleep(forTimeInterval: seconds)
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? data.write(to: URL(fileURLWithPath: "\(shots)/\(name).png"))
        NSLog("STREAK-PICTURE %@", name)
    }

    @discardableResult
    private func see(_ id: String, _ timeout: TimeInterval = 60) -> Bool {
        let found = element(id).waitForExistence(timeout: timeout)
        XCTAssertTrue(found, "not on screen: \(id)")
        return found
    }

    private func closeDailyCard() {
        let notNow = app.buttons["Not now"].firstMatch
        if notNow.exists { notNow.tap() }
    }

    // MARK: Screen 1 and 2: the bin

    func testScreen01And02Bin() {
        launch(["-cloudfull-streak-off", "-cloudfull-bin-bytes=12", "-cloudfull-bin-tip-long"])
        see("rail_trash", 90)
        see("bin_tip", 30)
        picture("01-bin-tip", after: 0.8)
        // A video in the bin, so the bin has a list and a button.
        element("bin_tip").tap()
        see("trash_empty_state", 15)
        app.buttons["Done"].firstMatch.tap()
        let delete = element("rail_trash")
        for _ in 0..<4 {
            if delete.isEnabled { break }
            Thread.sleep(forTimeInterval: 1)
        }
        delete.tap()
        Thread.sleep(forTimeInterval: 2)
        closeDailyCard()
        element("bin_open").tap()
        see("trash_empty", 20)
        see("bin_goal_card", 20)
        picture("02-bin-card", after: 1.5)
    }

    // MARK: Screens 3 to 6: after Empty Bin

    private func cleared(_ args: String, name: String) {
        launch(["-cloudfull-streak=12", "-cloudfull-nextplan=\(args)"])
        see("start_cleared", 90)
        picture(name, after: 4)
    }

    func testScreen03Plan() { cleared("78,12,12", name: "03-cleared-plan") }
    func testScreen04Near() { cleared("260,12,12", name: "04-cleared-near") }
    func testScreen05Total() { cleared("30,6,2", name: "05-cleared-total") }

    func testScreen06Reached() {
        cleared("45,15,15", name: "06-cleared-reached")
        element("cleared_show_me_how").tap()
        see("cleared_steps_title", 10)
        picture("06b-steps", after: 1)
    }

    // MARK: Screens 7 to 10: the streak message

    func testScreen07FirstDay() {
        launch(["-cloudfull-streak=1"])
        see("streak_pill", 90)
        picture("07-pill-first-day", after: 1.5)
    }

    func testScreen08EachDay() {
        launch(["-cloudfull-streak=5"])
        see("streak_pill", 90)
        picture("08-pill-day-5", after: 1.5)
    }

    func testScreen09BigDay() {
        launch(["-cloudfull-streak=7", "-cloudfull-streak-best=7", "-cloudfull-streak-cleared=40"])
        see("streak_screen", 90)
        picture("09-big-day", after: 1.5)
    }

    func testScreen08PillUnderLimitedBar() {
        launch(["-cloudfull-fake-limited-bar", "-cloudfull-streak=5"])
        see("streak_pill", 90)
        picture("08b-pill-under-limited-bar", after: 1.5)
    }

    /// Fix 11: the full screen covers the Limited-access bar (a Debug switch shows the bar with full access).
    func testScreen09OverLimitedBar() {
        launch(["-cloudfull-fake-limited-bar", "-cloudfull-streak=7", "-cloudfull-streak-best=7", "-cloudfull-streak-cleared=40"])
        see("streak_screen", 90)
        picture("09b-big-day-over-limited-bar", after: 1.5)
        XCTAssertFalse(element("limited_access_bar").isHittable, "the bar is not covered by the full screen")
    }

    func testScreen10And12WelcomeBack() {
        launch(["-cloudfull-streak-broken=12", "-cloudfull-streak-cleared=40"])
        see("streak_screen", 90)
        picture("10-welcome-back", after: 1.5)
        element("streak_close").tap()
        Thread.sleep(forTimeInterval: 2)
        closeDailyCard()
        openSettings()
        turnOn("settings_streak_reminder_enabled")
        turnOn("settings_reminder_enabled")
        picture("12-settings-after-break", after: 1)
    }

    // MARK: Largest text size (AX5): the content scrolls, the last line ends above the buttons

    private static func buttonLabels(_ node: XCUIElementSnapshot) -> [String] {
        (node.elementType == .button ? [node.label] : []) + node.children.flatMap(buttonLabels)
    }

    /// Picture at the top, scroll to the end, picture, and prove: no text of the content sits lower than the top of the
    /// first button (the button area has a solid background, so nothing shows behind the buttons either).
    private func ax5Check(_ name: String, container: String, buttonIds: [String], scrolls: Int = 8) {
        picture("\(name)-top", after: 3)
        for _ in 0..<scrolls {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.40))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)))
            Thread.sleep(forTimeInterval: 0.4)
        }
        picture("\(name)-end", after: 1)
        let buttonTop = buttonIds.map { element($0) }.filter { $0.exists }.map { $0.frame.minY }.min() ?? 10_000
        XCTAssertLessThan(buttonTop, 10_000, "no button found for \(name)")
        // One snapshot for all labels: the feed behind the screen can lose a button while they are read one by one.
        let buttonLabels = Set((try? app.snapshot()).map(Self.buttonLabels) ?? [])
        var lowest: CGFloat = 0
        var lowestText = ""
        let texts = element(container).descendants(matching: .staticText).allElementsBoundByIndex
        XCTAssertFalse(texts.isEmpty, "no text found inside \(container)")
        for text in texts where text.exists && !buttonLabels.contains(text.label) && !text.label.isEmpty {
            let frame = text.frame
            if frame.height > 0, frame.maxY > lowest, frame.minY < 10_000 { lowest = frame.maxY; lowestText = text.label }
        }
        NSLog("STREAK-AX5 %@ lowest text ends at %f, buttons start at %f (%@)", name, lowest, buttonTop, lowestText)
        XCTAssertLessThanOrEqual(lowest, buttonTop + 0.5, "\(name): the text \"\(lowestText)\" is not above the buttons")
    }

    func testAX5Screen03() {
        launch(["-cloudfull-streak=12", "-cloudfull-nextplan=78,12,12"], ax5: true)
        see("start_cleared", 90)
        ax5Check("ax5-03", container: "start_cleared", buttonIds: ["start_cleared_continue", "cleared_share"])
    }

    /// Proof that the check can fail: with no scroll, the text of screen 6 is still under the buttons.
    func testAX5CheckFailsWhenTextIsUnderTheButtons() {
        launch(["-cloudfull-streak=12", "-cloudfull-nextplan=45,15,15"], ax5: true)
        see("start_cleared", 90)
        // The expected failure must come from the text, not from a missing button or text.
        XCTAssertTrue(element("cleared_show_me_how").waitForExistence(timeout: 10) || element("start_cleared_continue").exists, "button missing")
        XCTAssertTrue(element("start_cleared").descendants(matching: .staticText).firstMatch.exists, "no text in the container")
        let options = XCTExpectedFailure.Options()
        options.issueMatcher = { $0.compactDescription.contains("is not above the buttons") }
        XCTExpectFailure("no scroll: text sits under the buttons", options: options) {
            ax5Check("ax5-06-noscroll", container: "start_cleared", buttonIds: ["cleared_show_me_how", "start_cleared_continue"], scrolls: 0)
        }
    }

    func testAX5Screen06() {
        launch(["-cloudfull-streak=12", "-cloudfull-nextplan=45,15,15"], ax5: true)
        see("start_cleared", 90)
        ax5Check("ax5-06", container: "start_cleared", buttonIds: ["cleared_show_me_how", "start_cleared_continue"])
    }

    func testAX5Screen09() {
        launch(["-cloudfull-streak=7", "-cloudfull-streak-best=7", "-cloudfull-streak-cleared=40"], ax5: true)
        see("streak_screen", 90)
        ax5Check("ax5-09", container: "streak_screen", buttonIds: ["streak_close", "streak_share"])
    }

    func testAX5Screen10() {
        launch(["-cloudfull-streak-broken=12", "-cloudfull-streak-cleared=40"], ax5: true)
        see("streak_screen", 90)
        ax5Check("ax5-10", container: "streak_screen", buttonIds: ["streak_close"])
    }

    // MARK: Settings

    func testScreen11Settings() {
        launch(["-cloudfull-streak=30"])          // the best streak is 30 from now on
        see("streak_screen", 90)
        launch(["-cloudfull-streak=12"])
        see("streak_pill", 90)
        openSettings()
        turnOn("settings_streak_reminder_enabled")
        turnOn("settings_reminder_enabled")
        _ = element("settings_streak_reminder_time").waitForExistence(timeout: 10)
        _ = element("settings_reminder_time").waitForExistence(timeout: 10)
        picture("11-settings", after: 1)
    }

    // MARK: The top card of Settings (pictures 1 to 6) and the order of the buttons

    /// Opens Settings with a saved total and a streak, closes the streak message first, and takes a picture of the top.
    private func settingsTop(_ args: [String], name: String, ax5: Bool = false, bar: Bool = true) {
        launch(args, ax5: ax5)
        if element("streak_screen").waitForExistence(timeout: 20) { element("streak_close").tap() }
        else { _ = element("streak_pill").waitForExistence(timeout: 90) }
        Thread.sleep(forTimeInterval: 2)
        closeDailyCard()
        openSettings()
        see("settings_saved_total", 10)
        see("settings_streak_current", 10)
        if bar { see("settings_streak_best", 10) }
        else { XCTAssertFalse(element("settings_streak_best").exists, "a best streak under 3 days shows no bar") }
        XCTAssertTrue(element("settings_cloud").exists, "the cloud is not in the card")
        picture(name, after: 1.5)
        // At the largest text size the card is taller than the screen: a second picture of the rest.
        if ax5 {
            app.swipeUp(velocity: .slow)
            picture(name + "-rest", after: 1.5)
        }
    }

    /// A return from the background must not close the message gate for good (start path A and older installs).
    func testScreenComesAfterAReturnFromTheBackground() {
        launch(["-cloudfull-streak=7", "-cloudfull-streak-best=7", "-cloudfull-streak-cleared=40",
                "-cloudfull-streak-after-return"])
        see("chin_nav_button")
        XCTAssertFalse(element("streak_screen").waitForExistence(timeout: 6), "the screen did not wait for the return")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 3)
        app.activate()
        see("streak_screen", 30)
        picture("13-screen-after-return")
        // The middle of the round button, as a finger does.
        element("streak_close").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(element("streak_screen").waitForNonExistence(timeout: 10), "the close button did not close the screen")
    }

    func testSettingsTop48GB12Days() {
        settingsTop(["-cloudfull-streak=12", "-cloudfull-streak-best=30", "-cloudfull-saved-gb=48"], name: "01-settings-48gb-12")
        XCTAssertTrue(element("settings_streak_best").label.contains("18"), "the bar does not say 18 days to go")
        XCTAssertTrue(element("settings_saved_total").label.contains("48"), "the saved total is not 48")
    }

    func testSettingsTop48GBNewRecord() {
        settingsTop(["-cloudfull-streak=31", "-cloudfull-streak-best=31", "-cloudfull-saved-gb=48"], name: "01b-settings-48gb-31-record")
        XCTAssertTrue(element("settings_streak_best").label.contains("31"), "the record bar does not say 31 days")
    }

    func testSettingsTop12TB1000Days() {
        settingsTop(["-cloudfull-streak=1000", "-cloudfull-streak-best=1000", "-cloudfull-saved-gb=1200"], name: "02-settings-12tb-1000")
    }

    func testSettingsTopZero1Day() {
        settingsTop(["-cloudfull-streak=1", "-cloudfull-streak-best=1", "-cloudfull-saved-gb=0"], name: "03-settings-0-1", bar: false)
    }

    func testSettingsTopLongLeftOnly() {
        settingsTop(["-cloudfull-streak=7", "-cloudfull-streak-best=30", "-cloudfull-saved-gb=1200"], name: "04a-settings-long-left")
    }

    func testSettingsTopLongRightOnly() {
        settingsTop(["-cloudfull-streak=1000", "-cloudfull-streak-best=1000", "-cloudfull-saved-gb=0"], name: "04b-settings-long-right")
    }

    func testSettingsTopLargestText() {
        settingsTop(["-cloudfull-streak=12", "-cloudfull-streak-best=30", "-cloudfull-saved-gb=48"], name: "05-settings-ax5", ax5: true)
    }

    func testSettingsTopGerman() {
        settingsTop(["-cloudfull-streak=12", "-cloudfull-streak-best=30", "-cloudfull-saved-gb=1200", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"],
                    name: "06-settings-de")
    }

    /// The main (navy) button is the lowest one on the cleared screen.
    func testButtonOrderCleared() {
        launch(["-cloudfull-streak=12", "-cloudfull-nextplan=78,12,12"])
        see("start_cleared", 90)
        see("cleared_share", 10)
        see("start_cleared_continue", 10)
        XCTAssertLessThan(element("cleared_share").frame.minY, element("start_cleared_continue").frame.minY,
                          "the navy button is not below the white one")
    }

    /// The same on the screen of a big day.
    func testButtonOrderBigDay() {
        launch(["-cloudfull-streak=7", "-cloudfull-streak-best=7", "-cloudfull-streak-cleared=40"])
        see("streak_screen", 90)
        see("streak_share", 10)
        XCTAssertLessThan(element("streak_share").frame.minY, element("streak_close").frame.minY,
                          "the navy button is not below the white one")
    }

    /// And on the plan reached screen and the steps page.
    func testButtonOrderReachedAndSteps() {
        launch(["-cloudfull-streak=12", "-cloudfull-nextplan=45,15,15"])
        see("start_cleared", 90)
        see("cleared_show_me_how", 10)
        XCTAssertLessThan(element("start_cleared_continue").frame.minY, element("cleared_show_me_how").frame.minY,
                          "the navy button is not below the white one")
        element("cleared_show_me_how").tap()
        see("cleared_steps_title", 10)
        XCTAssertLessThan(element("cleared_steps_done").frame.minY, element("cleared_steps_open").frame.minY,
                          "the navy button is not below the white one")
    }

    /// Taps a Settings switch at its right edge when it is off, and allows the iOS question when it comes.
    private func turnOn(_ id: String) {
        let toggle = element(id)
        guard toggle.waitForExistence(timeout: 10), (toggle.value as? String) != "1" else { return }
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        let allow = springboard.buttons["Allow"]
        if allow.waitForExistence(timeout: 4) { allow.tap() }
        Thread.sleep(forTimeInterval: 1)
    }

    private func openSettings() {
        element("chin_nav_button").tap()
        see("chin_nav_settings", 10)
        Thread.sleep(forTimeInterval: 1)
        element("chin_nav_settings").tap()
        see("settings_root", 15)
    }

    // MARK: A real Empty Bin, with no debug screen argument (fix round 1, part D)

    /// Swipes to a video whose Delete is on, deletes it, opens the bin, empties it, answers the iOS question, and takes
    /// a picture of the screen that follows. Path B's real walk is `StartPathUITests.testPathB` (a fresh install).
    private func realEmptyBin(path: String, prefix: String, access: String = "trial") {
        if app.state != .notRunning { app.terminate() }
        app.launchArguments = ["-cloudfull-reset-deck-state", "-cloudfull-access=\(access)", "-cloudfull-savings=78",
                               "-cloudfull-savings-storefront=USA", "-cloudfull-start-path=\(path)",
                               "-cloudfull-streak-off"] + layoutArguments
        app.launch()
        see("rail_trash", 90)
        let delete = element("rail_trash")
        for _ in 0..<6 {
            let deadline = Date().addingTimeInterval(8)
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
        element("bin_open").tap()
        see("trash_empty", 20)
        picture("\(prefix)-01-bin", after: 1.5)
        element("trash_empty").tap()
        let confirm = springboard.buttons["Delete"]
        if confirm.waitForExistence(timeout: 20) { confirm.tap() } else { XCTFail("no iOS Delete question") }
        see("start_cleared", 45)
        picture("\(prefix)-02-cleared", after: 3)
    }

    func testRealEmptyBinPathA() {
        realEmptyBin(path: "A", prefix: "R-A")
        element("start_cleared_continue").tap()
        // Path A: Keep going closes the screen, and the bin closes when it is empty.
        XCTAssertTrue(element("start_cleared").waitForNonExistence(timeout: 10), "the screen did not close")
        XCTAssertFalse(element("paywall_root").exists, "no price after an empty on path A")
        picture("R-A-03-after", after: 2)
    }
}
