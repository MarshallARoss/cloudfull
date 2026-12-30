//
//  ReferralWalkUITests.swift
//  CloudfullUITests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import StoreKitTest
import XCTest

/// "Give a month, get a month": two walks of the real app against the referral server in its local emulators.
/// One walk has this phone as the sharer, the other as the friend. Skipped without a server.
///
/// `TEST_RUNNER_CLOUDFULL_WALK_SERVER` is the server address. `TEST_RUNNER_CLOUDFULL_WALK_DIR` is a folder on
/// this Mac: the walk writes its pictures there and asks a helper script for the steps of the other person
/// (the server's `scripts/seed.mjs`), for the server's data and calls, and for a server that is down or
/// switched off. A request is the file `io/req-<n>`, its answer the file `io/res-<n>`.
final class ReferralWalkUITests: FeedUITestCase {

    private var server = ""
    private var folder = ""
    private var requests = 0
    private var pictures = 0
    /// Apple's test store. A UI test run does not get the scheme's StoreKit file by itself, and without one the
    /// app has no `AppTransaction`, which every call to our server needs.
    private var store: SKTestSession?

    override func setUpWithError() throws {
        try super.setUpWithError()
        let environment = ProcessInfo.processInfo.environment
        server = environment["CLOUDFULL_WALK_SERVER"] ?? ""
        folder = environment["CLOUDFULL_WALK_DIR"] ?? ""
        try XCTSkipIf(server.isEmpty || folder.isEmpty, "no referral server: run the walk script")
        // One wrong step does not end a walk: each difference is reported.
        continueAfterFailure = true
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Cloudfull.storekit")
        let session = try SKTestSession(contentsOf: file)
        session.resetToDefaultState()
        session.clearTransactions()
        store = session
    }

    // MARK: - Walk 1: this phone is the sharer

    func testSharerWalk() throws {
        step("gift")
        start(access: "monthly", extra: ["-cloudfull-referral-reset", "-cloudfull-referral-gift-due"])
        expect("referral_gift", within: 90)
        pause(4)
        picture("gift")
        readCalls()

        step("first-share")
        tap("referral_share_link")
        waitForShareSheet("first")
        picture("share-sheet-first")
        let made = readCalls()
        check(made.contains("POST /v1/me") && made.contains("make=true"), "no /v1/me with make at the tap")
        let code = ownCode(in: made)
        check(!code.isEmpty, "the server gave no code")
        // Without a code the rest of the walk says nothing.
        guard !code.isEmpty else {
            picture("no-code")
            return
        }
        note("sharer code \(code)")
        note(ask("dump codes,people"))
        closeShareSheet()
        pause(2)
        picture("after-cancel")
        if element("referral_push_ask").waitForExistence(timeout: 8) {
            note("after a cancelled share sheet on the gift screen: the message question (43) came")
            picture("push-question")
            tap("referral_no")
        } else {
            note("after a cancelled share sheet on the gift screen: no message question")
            if element("referral_skip").exists { tap("referral_skip") }
        }
        check(element("referral_gift").waitForNonExistence(timeout: 10), "the gift screen did not go")
        readCalls()

        step("settings-first")
        openSettings()
        expect("referral_settings_gift")
        picture("settings-rows")
        check(element("referral_settings_push").exists, "no message switch after the question was answered")
        if element("referral_settings_push").exists {
            note("message switch value \(element("referral_settings_push").value as? String ?? "?")")
        }
        tap("referral_settings_gift")
        expect("referral_share")
        picture("share-0-0-0")
        checkCounts(joined: 0, paid: 0, months: 0)

        step("copy-share")
        tap("referral_share_link")
        if !waitForShareSheet("copy") {
            picture("copy-no-sheet")
            check(false, "a tap on the middle of Share my link showed no share sheet")
            // Seen after the gift screen's share sheet was swiped away: the upper part of the button still works.
            element("referral_share_link").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
            waitForShareSheet("copy-upper-tap")
        }
        copyInShareSheet()
        pause(2)
        check(element("referral_share").waitForNonExistence(timeout: 10),
              "the share screen stayed after a completed share (Copy)")
        picture("after-copy")
        note("pasteboard after Copy: \(ask("pbpaste"))")
        readCalls()

        step("friend-joins")
        if element("referral_share").exists, element("referral_skip").exists { tap("referral_skip") }
        note(ask("seed friend-joins \(code)"))
        // The share screen and Settings read the server when the last read is older than 1 minute.
        pause(62)
        leaveAndOpenSettings()
        tap("referral_settings_gift")
        expect("referral_share")
        pause(3)
        picture("share-joined-1")
        checkCounts(joined: 1, paid: 0, months: 0)
        readCalls()
        tapUntilGone("referral_skip", screen: "referral_share", access: "monthly")

        step("friend-pays")
        note(ask("seed paid-before \(code)"))
        note(ask("seed friend-pays \(code) 1"))
        pause(62)
        leaveAndOpenSettings()
        expect("referral_friends_ready", within: 20)
        picture("settings-ready")
        readCalls()
        goToVideos()
        expect("referral_reward", within: 30)
        pause(2)
        picture("reward")
        readCalls()

        step("confirm-without-a-plan")
        // Apple's test store has no plan of this person yet, so it refuses an offer for subscribers.
        tap("referral_confirm")
        pause(12)
        picture("confirm-not-subscriber")
        note("confirm without a plan: " + readCalls())
        answerApplesAlert()
        pause(2)
        picture("confirm-not-subscriber-after")
        note("app alert: \(alertText())")
        dismissAlert()

        step("confirm")
        // A sharer with a monthly plan, as the person of screen 29 has.
        do {
            try store?.buyProduct(productIdentifier: "com.cloudfull.app.unlock.monthly.100b")
        } catch {
            note("the test store did not sell the monthly plan: \(error)")
        }
        pause(3)
        if !element("referral_reward").exists {
            note("the reward screen went when the plan came")
            leaveAndOpenSettings()
            if element("referral_friends_ready").exists { tap("referral_friends_ready") }
        }
        if element("referral_confirm").waitForExistence(timeout: 10) {
            tap("referral_confirm")
            pause(6)
            picture("confirm-apple-sheet")
            dumpTrees("confirm")
            note("confirm with a plan: " + readCalls())
            finishApplesSheet("confirm")
            note("reward screen still up: \(element("referral_reward").exists)")
            if element("referral_reward").exists { swipeRewardAway() }
        } else {
            note("no Confirm with Apple after the plan was bought")
        }

        step("settings-after-confirm")
        leaveAndOpenSettings()
        pause(3)
        picture("settings-after-confirm")
        note("ready row after the confirm try: \(element("referral_friends_ready").exists)")
        readCalls()

        step("server-down-confirm")
        _ = ask("down")
        if element("referral_friends_ready").exists {
            tap("referral_friends_ready")
            expect("referral_reward")
            tap("referral_confirm")
            pause(8)
            picture("down-confirm")
            note("server down, confirm, alert: \(alertText())")
            check(!alertText().isEmpty, "server down: no alert at Confirm with Apple")
            dismissAlert()
            pause(1)
            if element("referral_reward").exists { swipeRewardAway() }
        } else {
            note("no ready row, so the confirm with the server down was not run")
        }

        step("server-down-share")
        if element("referral_settings_gift").waitForExistence(timeout: 5) {
            tap("referral_settings_gift")
            expect("referral_share")
            tap("referral_share_link")
            waitForShareSheet("server-down")
            picture("down-share-saved-code")
            closeShareSheet()
            pause(1)
            if element("referral_skip").exists { tap("referral_skip") }
        }
        readCalls()

        step("lapsed-server-up")
        _ = ask("up")
        app.terminate()
        start(access: "lapsed")
        expectPriceScreen()
        pause(4)
        picture("lapsed-price-15")
        note("price screen of a lapsed payer: free month button \(element("paywall_free_month_button").exists), "
             + "added check \(element("paywall_month_added").exists)")
        check(element("paywall_free_month_button").exists, "screen 15 did not come for a lapsed payer with a month")
        readCalls()

        step("lapsed-server-down")
        _ = ask("down")
        app.terminate()
        start(access: "lapsed")
        expectPriceScreen()
        pause(4)
        picture("down-lapsed-price-15")
        if element("paywall_free_month_button").exists {
            tap("paywall_free_month_button")
            pause(8)
            picture("down-lapsed-alert")
            note("server down, Start my free month, alert: \(alertText())")
            dismissAlert()
            pause(2)
            picture("down-lapsed-normal-offer")
            check(element("paywall_monthly").exists, "server down: the $1 plan did not come back (WI-1)")
            tapMonthlyAndCancel("down-lapsed-apple-sheet")
        } else {
            check(element("paywall_monthly").exists, "server down: no $1 plan")
        }
        readCalls()

        step("switch-off")
        _ = ask("up")
        _ = ask("off")
        app.terminate()
        start(access: "monthly", on: false, extra: ["-cloudfull-referral-gift-due"])
        expect("chin_nav_button", within: 60)
        pause(8)
        picture("off-feed")
        check(!element("referral_gift").exists, "switch off: the gift screen came")
        openSettings()
        pause(3)
        picture("off-settings")
        check(!element("referral_friends_header").exists, "switch off: the Friends section shows")
        check(!element("referral_settings_gift").exists, "switch off: the gift row shows")
        openLink("https://get.cloudfull.app/f/\(code)", access: "monthly", on: false)
        expect("chin_nav_button", within: 60)
        pause(5)
        picture("off-after-link")
        check(!element("referral_share").exists && !element("referral_already").exists,
              "switch off: the link showed a screen")
        app.terminate()
        start(access: "lapsed", on: false)
        expectPriceScreen()
        pause(4)
        picture("off-lapsed-price")
        check(!element("paywall_free_month_button").exists, "switch off: Start my free month shows")
        check(!element("paywall_enter_code").exists, "switch off: the code card shows")
        check(element("paywall_monthly").exists, "switch off: no $1 plan")
        let offCalls = readCalls()
        note("switch off, calls:\n\(offCalls)")
        check(!offCalls.contains("/v1/"), "switch off: the app called /v1/")

        step("delete")
        _ = ask("on")
        app.terminate()
        note("before delete:\n\(ask("dump codes,people,claims,grants"))")
        deleteByLink(access: "monthly")
        let forget = readCalls()
        check(forget.range(of: "POST /v1/forget [^\n]*-> 200", options: .regularExpression) != nil,
              "delete: no /v1/forget with 200")
        let after = ask("dump codes,people,claims,grants")
        note("after delete:\n\(after)")
        check(!after.contains("codes \(code)"), "delete: the code is still on the server")
        check(!after.contains("code=\(code) kind"), "delete: the person is still on the server")
        pause(2)
        leaveAndOpenSettings()
        pause(3)
        picture("settings-after-delete")
    }

    // MARK: - Walk 2: this phone is the friend

    func testFriendWalk() throws {
        // This phone's own code, for "This is your own code".
        step("own-code")
        start(access: "monthly", extra: ["-cloudfull-referral-reset"])
        openSettings()
        tap("referral_settings_gift")
        expect("referral_share")
        tap("referral_share_link")
        waitForShareSheet("own-code")
        let made = readCalls()
        let own = ownCode(in: made)
        check(!own.isEmpty, "no own code")
        guard !own.isEmpty else {
            picture("no-code")
            return
        }
        note("own code \(own)")
        closeShareSheet()
        pause(1)
        if element("referral_skip").exists { tap("referral_skip") }

        step("price")
        app.terminate()
        start(access: "none", extra: ["-cloudfull-referral-reset"])
        expectPriceScreen()
        expect("paywall_enter_code")
        pause(3)
        picture("price-two-cards")
        readCalls()

        step("wrong-code")
        tap("paywall_enter_code")
        expect("referral_code_field")
        picture("code-box")
        type("tzzzzzzz")
        tap("referral_code_add")
        expect("referral_code_error", within: 20)
        picture("code-wrong")
        note("wrong code: \(label("referral_code_error"))")
        check(label("referral_code_error").contains("can’t find this code"), "wrong code: not the words of 24")
        readCalls()

        step("own-code-typed")
        clearField()
        type(own.lowercased())
        tap("referral_code_add")
        pause(4)
        picture("code-own")
        note("own code: \(label("referral_code_error"))")
        check(label("referral_code_error").contains("your own code"), "own code: not the words of 25")
        readCalls()

        step("good-code")
        let first = seededCode()
        clearField()
        type(first)
        tap("referral_code_add")
        check(element("referral_code_field").waitForNonExistence(timeout: 20), "the box stayed after a good code")
        expect("paywall_free_month_button", within: 15)
        pause(3)
        picture("price-19")
        check(element("paywall_code_added").exists, "no \"Code added\"")
        readCalls()

        step("apple-page")
        tap("paywall_free_month_button")
        pause(5)
        picture("apple-sheet-5s")
        dumpTrees("apple-sheet")
        note("pasteboard \(ask("pbpaste"))")
        leaveSystemSheet()
        pause(2)
        picture("after-apple-sheet")
        pause(17)
        picture("after-apple-sheet-19s")
        // Nothing was redeemed: the $1 plan is offered again for this visit, and the code stays saved.
        note("after Apple's sheet was closed, alert: \(alertText())")
        dismissAlert()
        pause(1)
        picture("after-apple-sheet-ok")
        check(app.buttons["Start 7-day free trial"].firstMatch.exists, "after Apple's sheet was closed: no $1 offer")
        readCalls()

        step("server-down-price")
        _ = ask("down")
        app.terminate()
        start(access: "none")
        expectPriceScreen()
        pause(4)
        picture("down-price-19")
        if element("paywall_free_month_button").exists {
            tap("paywall_free_month_button")
            pause(8)
            picture("down-alert")
            note("server down, Start my free month, alert: \(alertText())")
            check(!alertText().isEmpty, "server down: no alert at Start my free month")
            dismissAlert()
            pause(2)
        }
        picture("down-normal-offer")
        check(element("paywall_monthly").exists, "server down: the $1 plan did not come back (WI-1)")
        tapMonthlyAndCancel("down-apple-purchase-sheet")

        step("server-down-add")
        if element("paywall_enter_code").waitForExistence(timeout: 5) {
            tap("paywall_enter_code")
            // With no box the walk fails here and goes on with a second tap. A first tap that gave no box was the
            // "Message me" sheet over the button (the app's own counts showed it): it is closed above now.
            if !element("referral_code_field").waitForExistence(timeout: 8) {
                picture("first-tap-gave-no-box")
                check(false, "the first tap on Enter code gave no box")
                tap("paywall_enter_code")
            }
            expect("referral_code_field")
            type("tabcdefg")
            tap("referral_code_add")
            expect("referral_code_error", within: 20)
            picture("down-add")
            note("server down, Add: \(label("referral_code_error"))")
            swipeSheetAway()
        }
        readCalls()

        step("link")
        _ = ask("up")
        app.terminate()
        start(access: "none", extra: ["-cloudfull-referral-reset"])
        expectPriceScreen()
        expect("paywall_enter_code")
        let linked = seededCode()
        readCalls()
        openLink("https://get.cloudfull.app/f/\(linked)", access: "none")
        expectPriceScreen()
        pause(8)
        picture("price-after-link")
        let linkCalls = readCalls()
        note("link, calls:\n\(linkCalls)")
        check(element("paywall_free_month_button").exists, "the link did not give the free month price screen")
        check(linkCalls.contains("source=\"link\""), "no claim with source link")

        step("free-week-code")
        app.terminate()
        start(access: "trial", extra: ["-cloudfull-referral-reset"])
        expect("chin_nav_button", within: 60)
        let third = seededCode()
        openSettings()
        expect("referral_settings_code")
        picture("week-settings")
        tap("referral_settings_code")
        expect("referral_code_field")
        picture("week-code-box")
        type(third)
        readCalls()
        tap("referral_code_add")
        pause(6)
        picture("week-apple-sheet")
        note("free week, add:\n\(readCalls())")
        leaveSystemSheet()
        pause(2)
        picture("week-after-sheet")
        swipeSheetAway()

        step("apple-says-joined")
        note(ask("seed apple-says \(third) joined"))
        // The check of the return ends after 16 seconds, and a new read of our server is due after 60.
        pause(65)
        XCUIDevice.shared.press(.home)
        pause(3)
        app.activate()
        if !element("referral_added").waitForExistence(timeout: 30) {
            check(false, "screen 39 did not come after a return to the front")
            picture("added-not-after-return")
            // A cold start shows it: the message gate still waits for a store read that only path B ends.
            app.terminate()
            start(access: "trial")
        }
        expect("referral_added", within: 40)
        pause(2)
        picture("added")
        note("added screen text: \(label("referral_title")) / \(label("referral_body"))")
        note("apple says joined, calls:\n\(readCalls())")
        if element("referral_keep_going").exists { tap("referral_keep_going") }
        leaveAndOpenSettings()
        pause(3)
        picture("week-settings-joined")
        check(!element("referral_settings_code").exists, "the code row stays after the free month is added")
        check(element("referral_settings_gift").exists, "no gift row in the free week")

        step("apple-says-paid")
        note(ask("seed apple-says \(third) paid"))
        pause(62)
        leaveAndOpenSettings()
        pause(5)
        picture("settings-paid")
        note("apple says paid, calls:\n\(readCalls())")
        note("data:\n\(ask("dump codes,claims"))")

        step("switch-off")
        _ = ask("off")
        app.terminate()
        start(access: "none", on: false)
        expectPriceScreen()
        pause(5)
        picture("off-price")
        check(!element("paywall_free_month_button").exists, "switch off: Start my free month shows")
        check(!element("paywall_enter_code").exists, "switch off: the code card shows")
        check(element("paywall_support").exists, "switch off: no Message me card")
        openLink("https://get.cloudfull.app/f/\(linked)", access: "none", on: false)
        expectPriceScreen()
        pause(5)
        picture("off-price-after-link")
        check(!element("referral_code_field").exists && !element("paywall_free_month_button").exists,
              "switch off: the link did something")
        app.terminate()
        start(access: "trial", on: false)
        openSettings()
        pause(3)
        picture("off-settings")
        check(!element("referral_friends_header").exists, "switch off: the Friends section shows")
        let offCalls = readCalls()
        note("switch off, calls:\n\(offCalls)")
        check(!offCalls.contains("/v1/"), "switch off: the app called /v1/")

        step("delete")
        _ = ask("on")
        app.terminate()
        note("before delete:\n\(ask("dump codes,people,claims"))")
        deleteByLink(access: "trial")
        let forget = readCalls()
        check(forget.range(of: "POST /v1/forget [^\n]*-> 200", options: .regularExpression) != nil,
              "delete: no /v1/forget with 200")
        let after = ask("dump codes,people,claims")
        note("after delete:\n\(after)")
        check(!after.contains("codes \(own)"), "delete: the own code is still on the server")
        check(!after.contains("code=\(own) kind"), "delete: the person is still on the server")
        check(!after.contains("code=\(third) status"), "delete: the claim is still on the server")
        pause(2)
        leaveAndOpenSettings()
        pause(3)
        picture("settings-after-delete")
    }

    // MARK: - The helper script

    private func ask(_ request: String) -> String {
        requests += 1
        let name = String(format: "%03d", requests)
        let file = "\(folder)/io/req-\(name)"
        let answer = "\(folder)/io/res-\(name)"
        do {
            try request.write(toFile: file, atomically: true, encoding: .utf8)
        } catch {
            XCTFail("cannot write a request: \(error)")
            return ""
        }
        let deadline = Date().addingTimeInterval(120)
        while Date() < deadline {
            if let text = try? String(contentsOfFile: answer, encoding: .utf8) {
                return text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTFail("no answer to \(request)")
        return ""
    }

    private func step(_ name: String) {
        _ = ask("mark \(name)")
        note("\n## STEP \(name)")
    }

    /// The calls of the app since the step began.
    @discardableResult
    private func readCalls() -> String {
        let calls = ask("log")
        note("calls so far in this step:\n\(calls.isEmpty ? "(none)" : calls)")
        return calls
    }

    /// The code of the first answer of this text that has one.
    private func ownCode(in calls: String) -> String {
        guard let found = calls.range(of: "state{code=T[0-9A-Z]{7}", options: .regularExpression) else { return "" }
        return String(calls[found].suffix(8))
    }

    /// A new person with a code, made by the server's script.
    private func seededCode() -> String {
        let out = ask("seed sharer")
        note(out)
        guard let found = out.range(of: "code T[0-9A-Z]{7}", options: .regularExpression) else {
            XCTFail("seed sharer gave no code: \(out)")
            return ""
        }
        return String(out[found].suffix(8))
    }

    private func note(_ text: String) {
        let path = "\(folder)/notes.txt"
        let line = text + "\n"
        if let handle = FileHandle(forWritingAtPath: path) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? line.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }

    private func check(_ condition: Bool, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        if !condition {
            note("DIFFERENCE: \(message)")
            XCTFail(message, file: file, line: line)
        }
    }

    // MARK: - The app

    private func start(access: String, on: Bool = true, extra: [String] = []) {
        app.launchArguments = ["-cloudfull-streak-off", "-cloudfull-onboarding-stage=done",
                               "-cloudfull-access=\(access)", "-cloudfull-server=\(server)"]
            + (on ? ["-cloudfull-referral-on"] : []) + extra
        app.launch()
        grantPhotoAccessIfAsked()
    }

    /// A tap that must close a screen. A tap that does nothing is a failure of the walk: what takes the touch goes to
    /// the notes, and a cold start lets the walk go on.
    private func tapUntilGone(_ button: String, screen: String, access: String) {
        tap(button)
        guard !element(screen).waitForNonExistence(timeout: 5) else { return }
        picture("tap-did-nothing-" + button)
        check(false, "a tap on \(button) did nothing")
        let frame = element(button).frame
        note("button \(button) frame \(frame), hittable \(element(button).isHittable)")
        dumpTrees("tap-did-nothing-" + button)
        app.terminate()
        start(access: access)
        expect("chin_nav_button", within: 60)
        openSettings()
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func label(_ id: String) -> String {
        element(id).exists ? element(id).label : ""
    }

    private func expect(_ id: String, within seconds: TimeInterval = 15, file: StaticString = #filePath,
                        line: UInt = #line) {
        if !element(id).waitForExistence(timeout: seconds) {
            check(false, "\(id) did not show in \(Int(seconds)) s", file: file, line: line)
            picture("missing-\(id)")
            dumpTrees("missing-\(id)")
        }
    }

    /// The price screen. A person whose plan ended goes through the onboarding again before it.
    private func expectPriceScreen() {
        let deadline = Date().addingTimeInterval(90)
        while !element("paywall_root").exists, Date() < deadline {
            let skip = app.buttons["onboarding_skip"].firstMatch
            if skip.exists, skip.isHittable {
                skip.tap()
            } else if !element("paywall_root").waitForExistence(timeout: 2) {
                // The onboarding's main button stands at the bottom; its words differ from screen to screen.
                app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.914)).tap()
            }
            pause(1)
        }
        expect("paywall_root", within: 5)
    }

    private func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let target = element(id)
        guard target.waitForExistence(timeout: 10) else {
            check(false, "cannot tap \(id): it does not exist", file: file, line: line)
            picture("missing-\(id)")
            dumpTrees("missing-\(id)")
            return
        }
        let deadline = Date().addingTimeInterval(5)
        while !target.isHittable, Date() < deadline { pause(0.25) }
        // The middle, as a finger does. `target.tap()` can pick a corner outside the round button: XCUITest looks for
        // a free point and sees the Settings rows behind our full screen.
        target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    private func pause(_ seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
    }

    private func picture(_ name: String) {
        pictures += 1
        let file = String(format: "%@/shots/%02d-%@.png", folder, pictures, name)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: file))
    }

    private func dumpTrees(_ name: String) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let text = app.debugDescription + "\n\n=== SPRINGBOARD ===\n" + springboard.debugDescription
        try? text.write(toFile: "\(folder)/trees/\(name).txt", atomically: true, encoding: .utf8)
    }

    private func openSettings() {
        tap("chin_nav_button")
        tap("chin_nav_settings")
        expect("settings_root")
    }

    private func goToVideos() {
        if !element("chin_nav_videos").exists { tap("chin_nav_button") }
        tap("chin_nav_videos")
    }

    /// Settings anew, so its rows read the server when a read is due.
    private func leaveAndOpenSettings() {
        if element("settings_root").exists {
            goToVideos()
            pause(2)
        }
        openSettings()
    }

    /// iOS opens a get.cloudfull.app link in the app only when that site serves its association file, and a
    /// simulator has no such site. So the app starts anew with the link, as a tap on it starts a closed app. No
    /// debugger touches the app.
    private func openLink(_ address: String, access: String, on: Bool = true) {
        app.terminate()
        start(access: access, on: on, extra: ["-cloudfull-open-link=\(address)"])
    }

    /// A screen of the friend feature that waits for this start comes first: it goes away, with a picture.
    private func clearWaitingScreens() {
        for (screen, button) in [("referral_added", "referral_keep_going"), ("referral_gift", "referral_skip")]
        where element(screen).waitForExistence(timeout: screen == "referral_added" ? 8 : 2) {
            picture("waiting-" + screen)
            note("a waiting screen came first: \(screen)")
            tap(button)
            pause(2)
        }
    }

    private func checkCounts(joined: Int, paid: Int, months: Int) {
        let shown = ["joined", "paid", "months"].map { id -> String in
            let row = element("referral_count_\(id)")
            return row.exists ? (row.value as? String ?? "?") : "-"
        }
        note("counts on screen \(shown)")
        check(shown == ["\(joined)", "\(paid)", "\(months)"], "counts \(shown), expected \([joined, paid, months])")
    }

    /// The system share sheet can need many seconds after the server's answer.
    @discardableResult
    private func waitForShareSheet(_ name: String) -> Bool {
        let began = Date()
        let sheet = app.otherElements["ActivityListView"].firstMatch
        let close = app.buttons["header.closeButton"].firstMatch
        while Date().timeIntervalSince(began) < 45 {
            if sheet.exists && sheet.isHittable || close.exists && close.isHittable {
                note("share sheet (\(name)) after \(Int(Date().timeIntervalSince(began).rounded())) s")
                pause(2)
                dumpTrees("share-sheet-\(name)")
                return true
            }
            pause(0.5)
        }
        note("share sheet (\(name)): not seen in 45 s")
        dumpTrees("share-sheet-\(name)")
        return false
    }

    private func closeShareSheet() {
        let close = app.buttons["header.closeButton"].firstMatch
        if close.exists {
            close.tap()
        } else if app.buttons["Close"].firstMatch.exists {
            app.buttons["Close"].firstMatch.tap()
        } else {
            note("share sheet: no close button found, swiped down")
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
                .press(forDuration: 0.05, thenDragTo: app.windows.firstMatch
                    .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        }
        pause(2)
    }

    private func copyInShareSheet() {
        let copy = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Copy'")).firstMatch
        if copy.waitForExistence(timeout: 8) {
            picture("share-sheet-copy")
            copy.tap()
        } else {
            note("share sheet: no Copy action found")
            picture("share-sheet-no-copy")
            closeShareSheet()
        }
    }

    /// Our own full screens are modal, so XCUITest counts them as alerts too: they are left out.
    private var realAlert: XCUIElement {
        app.alerts.matching(NSPredicate(format: "NOT (identifier BEGINSWITH 'referral_')")).firstMatch
    }

    private func alertText() -> String {
        let alert = realAlert
        guard alert.waitForExistence(timeout: 3) else { return "" }
        return alert.staticTexts.allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty }.joined(separator: " | ")
    }

    private func dismissAlert() {
        let alert = realAlert
        guard alert.exists else { return }
        let ok = alert.buttons["OK"]
        (ok.exists ? ok : alert.buttons.firstMatch).tap()
        pause(1)
    }

    /// An alert that Apple's side shows over the app: its words go to the notes, then its OK.
    @discardableResult
    private func answerApplesAlert() -> Bool {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let alert = springboard.alerts.firstMatch
        guard alert.waitForExistence(timeout: 3) else { return false }
        note("Apple's alert: \(alert.label)")
        let ok = alert.buttons["OK"]
        (ok.exists ? ok : alert.buttons.firstMatch).tap()
        pause(2)
        return true
    }

    /// Apple's sheet (purchase or code): its close or cancel button, wherever the system put it.
    private func leaveSystemSheet() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        // A slow computer can still be sliding the sheet in: look again for some time.
        let deadline = Date().addingTimeInterval(20)
        repeat {
            if answerApplesAlert() { return }
            for source in [app!, springboard] {
                for name in ["Cancel", "Close", "xmark", "dismiss", "Done", "Dismiss"] {
                    let button = source.buttons[name].firstMatch
                    if button.exists, button.isHittable {
                        note("left Apple's sheet with the button \(name)")
                        button.tap()
                        pause(2)
                        return
                    }
                }
            }
            pause(1)
        } while Date() < deadline
        note("no button of an Apple sheet found")
    }

    /// Goes through Apple's test sheet to its end, as far as the simulator can go.
    private func finishApplesSheet(_ name: String) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for turn in 1...3 {
            var tapped = false
            for source in [springboard, app!] where !tapped {
                for title in ["Subscribe", "Confirm", "Buy", "Purchase", "Redeem"] where !tapped {
                    let button = source.buttons[title].firstMatch
                    if button.exists, button.isHittable {
                        note("Apple's sheet: tapped \(title)")
                        button.tap()
                        tapped = true
                    }
                }
            }
            if !tapped { tapped = answerApplesAlert() }
            if !tapped { break }
            pause(8)
            picture("\(name)-apple-\(turn)")
        }
        leaveSystemSheet()
        pause(2)
        picture("\(name)-after")
        note("app alert: \(alertText())")
        dismissAlert()
    }

    private func tapMonthlyAndCancel(_ name: String) {
        guard element("paywall_monthly").exists else { return }
        tap("paywall_monthly_button")
        pause(6)
        picture(name)
        dumpTrees(name)
        leaveSystemSheet()
        pause(2)
        dismissAlert()
        closeMessageSheet(name)
    }

    /// The "Message me" sheet: one time per install, after Apple's buy window is closed. It covers the price screen
    /// until a swipe down.
    private func closeMessageSheet(_ name: String) {
        let support = element("paywall_message_sheet_support")
        guard support.waitForExistence(timeout: 4) else {
            note("no Message me sheet after \(name)")
            return
        }
        pause(1)
        picture(name + "-message-sheet")
        note("the Message me sheet came after \(name): swiped down")
        let window = app.windows.firstMatch
        support.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: -2))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        check(support.waitForNonExistence(timeout: 5), "the Message me sheet did not close")
    }

    private func type(_ text: String) {
        tap("referral_code_field")
        element("referral_code_field").typeText(text)
    }

    private func clearField() {
        let field = element("referral_code_field")
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12))
    }

    private func swipeSheetAway() {
        guard element("referral_code_field").exists else { return }
        let title = element("referral_code_title")
        let from = title.exists ? title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            : app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: app.windows.firstMatch
            .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        pause(1.5)
    }

    private func swipeRewardAway() {
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)))
        pause(1.5)
    }

    /// Starts the app again with the delete link, as a tap on it does, and taps Delete.
    private func deleteByLink(access: String) {
        app.terminate()
        start(access: access, extra: ["-cloudfull-open-link=https://get.cloudfull.app/delete"])
        let alert = realAlert
        guard alert.waitForExistence(timeout: 15) else {
            check(false, "the delete link showed no alert")
            picture("delete-no-alert")
            return
        }
        picture("delete-alert")
        note("delete alert: \(alertText())")
        alert.buttons["Delete"].tap()
        pause(5)
        picture("after-delete")
        let left = alertText()
        if !left.isEmpty {
            check(false, "delete ended with an alert: \(left)")
            dismissAlert()
        }
        expect("chin_nav_button", within: 60)
        // The switch-off step of walk 1 left a gift due: a screen that waited may stand over the feed.
        clearWaitingScreens()
    }
}
