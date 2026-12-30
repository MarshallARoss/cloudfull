//
//  ReferralPriceUITests.swift
//  CloudfullUITests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import XCTest

/// "Give a month, get a month" on the price screen and in Settings, in the running app. No test here talks to
/// our server: the fake server, or for the switch-off case an address on this machine where nothing listens.
final class ReferralPriceUITests: FeedUITestCase {

    private static let featureOn = ["-cloudfull-referral-on", "-cloudfull-server=fake"]

    /// The app keeps a friend's code across launches, so the run starts with `-cloudfull-referral-reset`.
    func testPriceScreenCardsAndCodeBox() throws {
        launch(resettingState: true,
               extraArguments: ["-cloudfull-access=none", "-cloudfull-referral-reset"] + Self.featureOn)
        XCTAssertTrue(element("paywall_root").waitForExistence(timeout: 20), "the price screen did not rise")
        XCTAssertTrue(element("paywall_support").waitForExistence(timeout: 5), "no \"Message me\" card")
        for id in ["paywall_monthly", "paywall_lifetime", "paywall_restore"] {
            XCTAssertTrue(element(id).waitForExistence(timeout: 5), "\(id) does not exist")
        }
        keepShot("referral_price")
        XCTAssertFalse(element("paywall_code_added").exists, "the reset left a friend code")

        let enter = element("paywall_enter_code")
        XCTAssertTrue(enter.waitForExistence(timeout: 5), "no \"Enter code\" card")
        enter.tap()

        let field = element("referral_code_field")
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the code box did not open")
        let add = element("referral_code_add")
        XCTAssertTrue(element("referral_code_paste").exists, "no Paste button")

        // "Add" is always navy. With an empty field it sends nothing and puts the cursor in the field.
        add.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the cursor did not go to the field")
        XCTAssertFalse(element("referral_code_error").exists)
        keepShot("referral_code_empty_tap")

        field.typeText("k7mwp4xr")
        XCTAssertEqual(field.value as? String, "K7MWP4XR", "the field did not turn the text to upper case")
        XCTAssertTrue(add.isEnabled)
        keepShot("referral_code_box")
        add.tap()

        // A good answer closes the box. An error keeps the box and the text.
        let error = element("referral_code_error")
        let gone = NSPredicate(format: "exists == false")
        let closed = XCTNSPredicateExpectation(predicate: gone, object: field)
        if XCTWaiter().wait(for: [closed], timeout: 20) == .completed {
            XCTAssertTrue(element("paywall_free_month_button").waitForExistence(timeout: 10),
                          "the box closed but the price screen did not change")
            XCTAssertTrue(element("paywall_code_added").exists)
            keepShot("referral_code_added")
        } else {
            XCTAssertTrue(error.exists, "the box stayed open with no error line")
            XCTAssertEqual(field.value as? String, "K7MWP4XR", "the text did not stay after an error")
            keepShot("referral_code_error")
        }
    }

    func testPriceScreenWithSwitchOffHasOneCard() {
        launch(resettingState: true, extraArguments: ["-cloudfull-access=none", "-cloudfull-server=http://127.0.0.1:9"])
        XCTAssertTrue(element("paywall_root").waitForExistence(timeout: 20), "the price screen did not rise")
        XCTAssertTrue(element("paywall_support").waitForExistence(timeout: 5))
        XCTAssertFalse(element("paywall_enter_code").exists, "the code card shows with the switch off")
        XCTAssertFalse(element("paywall_free_month_button").exists)
        keepShot("referral_price_off")
    }

    func testSettingsFriendsSection() {
        launch(resettingState: true, extraArguments: ["-cloudfull-access=lifetime"] + Self.featureOn)
        openSettings()
        XCTAssertTrue(element("referral_settings_gift").waitForExistence(timeout: 10), "no gift row for Lifetime")
        keepShot("referral_settings")
    }

    // MARK: - Helpers

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func keepShot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func openSettings() {
        let button = element("chin_nav_button")
        XCTAssertTrue(button.waitForExistence(timeout: 20), "no navigation button")
        button.tap()
        let tab = element("chin_nav_settings")
        XCTAssertTrue(tab.waitForExistence(timeout: 5), "the Settings tab did not appear")
        tab.tap()
        XCTAssertTrue(element("settings_root").waitForExistence(timeout: 5))
    }
}
